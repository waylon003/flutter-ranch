<script setup lang="ts">
import Choice from '../Choice.vue'
import {NInput,useMessage} from 'naive-ui'
import { reactive, ref,watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { useSession } from '../session'
import { useAction, type Ranch, type Membership } from './workspace'
import PanelDialog from './PanelDialog.vue'

const { t } = useI18n()
const props = defineProps<{ ranch?: Ranch }>()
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
  state_code: ranch?.state_code ?? 'NSW', time_zone: ranch?.time_zone ?? 'Australia/Sydney',
})
const lat = ref(String(ranch?.latitude ?? ''))
const lng = ref(String(ranch?.longitude ?? ''))
const removing = ref(false)
const suggest=ref(false)
const localities=ref<{label:string;value:string}[]>([])
watch(()=>[form.state_code,form.locality],([state,q],_,cleanup)=>{
 localities.value=[]
 const controller=new AbortController()
 const timer=setTimeout(async()=>{
  try{
   const rows=await session.api<{name:string;postcode:string}[]>('ranch','/system/au-localities?'+new URLSearchParams({state_code:state,q:q.slice(0,100)}),'GET',undefined,controller.signal)
   localities.value=rows.map(x=>({label:x.name+' · '+x.postcode,value:x.name}))
  }catch{ /* 字典不可用时仍允许手填 */ }
 },220)
 cleanup(()=>{clearTimeout(timer);controller.abort()})
},{immediate:true})
function save() {
 if(!removing.value && !form.locality.trim()){error.value='invalid';return}
  void run(async () => {
    const body = { ...form, locality:form.locality.trim(), latitude: lat.value === '' ? null : Number(lat.value), longitude: lng.value === '' ? null : Number(lng.value) }
    if (ranch) {
      await session.api('ranch', '/ranches/' + ranch.id, removing.value ? 'DELETE' : 'PUT', removing.value ? undefined : body)
      toast.success(t('saved'));emit('saved', removing.value ? undefined : ranch.id)
    } else {
      const created = await session.api<Membership>('ranch', '/ranches', 'POST', body)
      toast.success(t('saved'));emit('saved', created.ranch.id)
    }
  })
}
</script>

<template>
  <PanelDialog :title="t(removing ? 'deleteRanch' : ranch ? 'editRanch' : 'newRanch')" :busy="busy" :error="error"
    :action="removing ? 'remove' : 'save'" :danger="removing" @cancel="emit('cancel')" @submit="save">
    <p v-if="removing">{{ t('confirmRemove', { name: ranch?.name }) }}</p>
    <div v-else class="fields">
      <label class="span-all">{{ t('ranchName') }}<input v-model.trim="form.name" required maxlength="120"></label>
      <label>{{ t('stateCode') }}
        <Choice v-model="form.state_code" :items="Object.keys(states)" raw @change="form.time_zone='Australia/'+states[form.state_code];form.locality=''"/>
      </label>
      <div class="locality">
      <label for="ranch-locality">{{t('locality')}}</label>
      <NInput v-model:value="form.locality" :input-props="{id:'ranch-locality',autocomplete:'off'}" :maxlength="120" :placeholder="t('locality')" @focus="suggest=true" @blur="suggest=false"/>
      <div v-if="suggest&&localities.length" class="suggestions"><button v-for="item in localities" :key="item.label" type="button" class="zone-choice" @mousedown.prevent @click="form.locality=item.value;suggest=false">{{item.label}}</button></div>
      </div>
      <label class="span-all">{{ t('address') }}<input v-model.trim="form.address" maxlength="300"></label>
      <label class="span-all">{{ t('timeZone') }}<Choice v-model="form.time_zone" :items="timezones" raw tag/></label>
      <label>{{ t('longitude') }}<input v-model="lng" type="number" min="-180" max="180" step="any" :required="lat !== ''"></label>
      <label>{{ t('latitude') }}<input v-model="lat" type="number" min="-90" max="90" step="any" :required="lng !== ''"></label>
      <button v-if="ranch" type="button" class="text-btn danger" @click="removing = true">{{ t('deleteRanch') }}</button>
    </div>
  </PanelDialog>
</template>
<style scoped>.locality{position:relative;display:grid;gap:6px;min-width:0}.suggestions{position:absolute;z-index:5;top:100%;background:var(--bg-surface);box-shadow:0 6px 20px var(--chart-grid);max-height:150px;overflow:auto;width:100%;border:1px solid var(--line);border-radius:8px}.zone-choice{padding:9px}</style>
