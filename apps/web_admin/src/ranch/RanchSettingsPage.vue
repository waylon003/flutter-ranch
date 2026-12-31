<script setup lang="ts">
import PageActions from '../PageActions.vue'
import { onMounted, ref } from 'vue'
import { NButton, NForm, NFormItem, NInput } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { inputTestAttrs } from '../components/ui'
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
        <NButton type="primary" :disabled="busy" data-testid="ranch-create-btn" @click="emit('change')">
          <template #icon><IconGlyph name="plus" /></template>
          {{ t('newRanch') }}
        </NButton>
      </div>
      <div v-for="invite in invitations" :key="invite.id" class="hint split mb-3">
        <div><b>{{invite.ranch_name}}</b> · {{t('role_'+invite.role)}}<br>{{t('expires')}} {{new Date(invite.expires_at).toLocaleDateString(locale)}}</div>
        <NButton type="primary" :disabled="busy" @click="emit('accept',invite)">{{t('acceptInvite')}}</NButton>
      </div>
      <div class="ranch-grid">
        <button v-for="m in members" :key="m.ranch.id" class="zone-choice" :aria-pressed="m.ranch.id===current.ranch.id"
          :disabled="busy||m.ranch.id===current.ranch.id" @click="emit('change',m.ranch.id)">
          <span class="split"><b class="ranch-item-title"><IconGlyph v-if="m.ranch.id===current.ranch.id" name="check" :size="14" class="ranch-item-check" /><span>{{ m.ranch.name }}</span></b><span class="badge">{{t('role_'+m.role)}}</span></span>
          <small>{{m.ranch.locality ? [m.ranch.locality,m.ranch.state_code].join(', ') : t('locationPending')}} · {{m.ranch.time_zone}}</small>
        </button>
      </div>
    </section>
    <section v-if="role==='owner'" class="card danger split">
      <div><h2>{{t('deleteRanch')}}</h2><small>{{t('emptyOnly')}}</small></div>
      <NButton type="error" ghost :disabled="busy" data-testid="ranch-delete-btn" @click="confirmRemoval">{{t('deleteRanch')}}</NButton>
    </section>
  </div>
  <PanelDialog v-if="removing" submit-test-id="ranch-delete-submit-btn" :title="t('deleteRanch')" :error="error" :busy="deleting" danger action="remove"
    :dirty="false" :disabled="confirmation!==current.ranch.name" @submit="remove" @cancel="removing=false">
    <p>{{t('confirmRemove',{name:current.ranch.name})}}</p>
    <NForm label-placement="top" :show-feedback="false" @submit.prevent="remove">
      <NFormItem :label="t('confirmName')" required>
        <NInput
          v-model:value="confirmation"
          clearable
          :input-props="inputTestAttrs('ranch-delete-confirm-input', { autocomplete: 'off', required: true, 'aria-label': t('confirmName') })"
        />
      </NFormItem>
    </NForm>
  </PanelDialog>
</template>
<style scoped>
.ranch-settings,.ranch-grid{display:grid;gap:18px;grid-template-columns:minmax(0,1fr)}
.ranch-settings{width:100%;max-width:1200px;margin-inline:auto}
.ranch-grid{grid-template-columns:repeat(auto-fill,minmax(min(260px,100%),1fr));gap:12px}
.zone-choice{border:1px solid var(--line);border-radius:10px}
.zone-choice[aria-pressed=true]{border-color:var(--brand-accent)}
.ranch-item-title{display:inline-flex;align-items:center;gap:6px;min-width:0}
.ranch-item-check{color:var(--brand-accent)}
.danger{border-color:color-mix(in srgb,var(--danger) 46%,white)}
</style>
