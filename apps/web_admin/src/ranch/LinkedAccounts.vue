<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { NButton, NForm, NFormItem, NInput } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { inputTestAttrs } from '../components/ui'
import {publicApi,useSession} from '../session'
import {providers as allProviders,authorize,socialError,type Identity,type Provider,type Ticket} from '../social'
import PanelDialog from './PanelDialog.vue'

const props=defineProps<{email:string;providers?:Provider[]}>()
const visibleProviders=computed(()=>allProviders.filter(p=>(props.providers??allProviders).includes(p)||!!find(p)))
defineEmits<{close:[]}>()
const session=useSession(),{t,locale}=useI18n()
const rows=ref<Identity[]>(),busy=ref(false),error=ref(''),code=ref('')
const operation=ref<{provider:Provider;identity?:Ticket;challenge_id:string}>()
const find=(provider:Provider)=>rows.value?.find(item=>item.provider===provider)
async function run(task:()=>Promise<void>){
  if(busy.value)return
  busy.value=true
  error.value=''
  try{await task()}catch(e){error.value=socialError(e)}
  finally{busy.value=false}
}
async function load(){rows.value=await session.api<Identity[]>('ranch','/me/identities')}
onMounted(()=>run(load))

function start(provider:Provider){
  void run(async()=>{
    const row=find(provider)
    if(row&&!row.can_unlink)return
    const identity=row?undefined:await authorize(provider)
    const {challenge_id}=await publicApi<{challenge_id:string}>('ranch','/auth/challenges',{
      identifier:{kind:'email',value:props.email},purpose:'manage_identity',locale:locale.value,
    })
    code.value=''
    operation.value={provider,identity,challenge_id}
  })
}
function confirm(){
  void run(async()=>{
    if(!operation.value)return
    const {provider,identity,challenge_id}=operation.value
    const verification={challenge_id,code:code.value}
    const row=find(provider)
    if(row)await session.api('ranch','/me/identities/'+row.id+'/unlink','POST',verification)
    else await session.api('ranch','/me/identities/link','POST',{identity,verification})
    operation.value=undefined
    await load()
  })
}
</script>
<template>
 <PanelDialog :title="t('socialSettings')" :busy="busy" :error="error" @cancel="$emit('close')">
   <template v-if="rows">
    <div v-for="provider in visibleProviders" :key="provider" class="mb-4">
     <div class="split">
      <strong>{{t(provider==='apple'?'socialAppleName':'socialGoogleName')}}</strong>
      <NButton size="small" :disabled="busy||!!operation||find(provider)?.can_unlink===false" @click="start(provider)">
        {{t(find(provider)?'socialRemove':'socialBind')}}
      </NButton>
     </div>
     <p>{{find(provider)?.provider_email}}</p>
     <small v-if="find(provider)?.can_unlink===false">{{t('socialLast')}}</small>
     <NForm v-if="operation?.provider===provider" label-placement="top" :show-feedback="false" @submit.prevent="confirm">
      <NFormItem :label="`${t('socialVerify')} ${email}`" required>
       <NInput
         v-model:value="code"
         clearable
         :maxlength="6"
         :input-props="inputTestAttrs('social-verify-code-input', { inputmode: 'numeric', autocomplete: 'one-time-code', 'aria-label': t('socialVerify') })"
       />
      </NFormItem>
      <NButton type="primary" class="mt-2" :disabled="busy||!/^\d{6}$/.test(code)" @click="confirm">{{t(find(provider)?'socialRemove':'socialConfirm')}}</NButton>
     </NForm>
    </div>
   </template>
 </PanelDialog>
</template>
