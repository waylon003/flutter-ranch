<script setup lang="ts">
import PageActions from '../PageActions.vue'
import { onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { allowExit } from '../guard'
import RanchEditor from './RanchEditor.vue'
import PanelDialog from './PanelDialog.vue'
import IconGlyph from './IconGlyph.vue'
import { useAction, useRanch, type Membership, type Invitation, type Zone } from './workspace'

const props=defineProps<{current: Membership; members: Membership[]; invitations: Invitation[]; busy: boolean}>()
const emit = defineEmits<{change:[id?:string]; accept:[invite:Invitation]; reload:[]}>()
const {t,locale}=useI18n()
const {role,api}=useRanch()
const zones=ref<Zone[]>([])
const removing=ref(false)
const confirmation=ref('')
const {run,error,busy:deleting}=useAction()
const outlines=useAction()
const loadZones=()=>outlines.run(async()=>{zones.value=await api('/zones')})
onMounted(loadZones)
async function refresh(){
  if(!await allowExit())return
  emit('reload')
  void loadZones()
}
async function confirmRemoval(){
  if(!await allowExit())return
  confirmation.value=''
  error.value=''
  removing.value=true
}
function remove(){
  if(role!=='owner'||confirmation.value!==props.current.ranch.name)return
  void run(async()=>{
    await api('','DELETE')
    removing.value=false
    emit('reload')
  })
}
</script>
<template>
  <PageActions :busy="busy||outlines.busy.value" @refresh="refresh"/>
  <div class="ranch-settings">
    <section class="card">
      <RanchEditor :key="JSON.stringify(current.ranch)" :ranch="current.ranch" :readonly="role!=='owner'" :zones="zones" @saved="emit('reload')"/>
      <p v-if="outlines.error.value" class="alert">{{t(outlines.error.value)}}</p>
    </section>
    <section class="card">
      <div class="split mb-4">
        <h2>{{t('allRanches')}} · {{members.length}}</h2>
        <button class="btn primary" :disabled="busy" @click="emit('change')"><IconGlyph name="plus"/>{{t('newRanch')}}</button>
      </div>
      <div v-for="invite in invitations" :key="invite.id" class="hint split mb-3">
        <div><b>{{invite.ranch_name}}</b> · {{t('role_'+invite.role)}}<br>{{t('expires')}} {{new Date(invite.expires_at).toLocaleDateString(locale)}}</div>
        <button class="btn primary" :disabled="busy" @click="emit('accept',invite)">{{t('acceptInvite')}}</button>
      </div>
      <div class="ranch-grid">
        <button v-for="m in members" :key="m.ranch.id" class="zone-choice" :aria-pressed="m.ranch.id===current.ranch.id"
          :disabled="busy||m.ranch.id===current.ranch.id" @click="emit('change',m.ranch.id)">
          <span class="split"><b>{{m.ranch.id===current.ranch.id?'✓ ':''}}{{m.ranch.name}}</b><span class="badge">{{t('role_'+m.role)}}</span></span>
          <small>{{m.ranch.locality ? [m.ranch.locality,m.ranch.state_code].join(', ') : t('locationPending')}} · {{m.ranch.time_zone}}</small>
        </button>
      </div>
    </section>
    <section v-if="role==='owner'" class="card danger split">
      <div><h2>{{t('deleteRanch')}}</h2><small>{{t('emptyOnly')}}</small></div>
      <button class="btn danger" :disabled="busy" @click="confirmRemoval">{{t('deleteRanch')}}</button>
    </section>
  </div>
  <PanelDialog v-if="removing" :title="t('deleteRanch')" :error="error" :busy="deleting" danger action="remove"
    :dirty="false" :disabled="confirmation!==current.ranch.name" @submit="remove" @cancel="removing=false">
    <p>{{t('confirmRemove',{name:current.ranch.name})}}</p>
    <label>{{t('confirmName')}}<input v-model="confirmation" class="field w-full" autocomplete="off" required></label>
  </PanelDialog>
</template>
<style scoped>
.ranch-settings,.ranch-grid{display:grid;gap:18px;grid-template-columns:minmax(0,1fr)}
.ranch-grid{grid-template-columns:repeat(auto-fill,minmax(min(260px,100%),1fr));gap:12px}
.zone-choice{border:1px solid var(--line);border-radius:10px}
.zone-choice[aria-pressed=true]{border-color:var(--brand-accent)}
.danger{border-color:color-mix(in srgb,var(--danger) 46%,white)}
</style>
