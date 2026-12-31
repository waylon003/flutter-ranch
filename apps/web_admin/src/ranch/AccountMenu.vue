<script setup lang="ts">
import { computed, h, ref } from 'vue'
import { NDropdown, NForm, NFormItem, NInput, useMessage } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { inputTestAttrs } from '../components/ui'
import {useSession} from '../session'
import PanelDialog from './PanelDialog.vue'
import LinkedAccounts from './LinkedAccounts.vue'
import {useSocial} from '../social'
import Choice from '../Choice.vue'
import DropFile from '../DropFile.vue'
import {useAction} from './workspace'
import {uploadMedia} from './media'
import IconGlyph from './IconGlyph.vue'
export interface Profile{id:string;display_name:string;email?:string;phone_e164?:string;active_ranch_id:string|null}
const props=defineProps<{user:Profile}>()
const emit=defineEmits<{logout:[];updated:[user:Profile]}>()
const session=useSession(),{t,locale}=useI18n(),toast=useMessage()
const {busy,error,run}=useAction()
const mode=ref(''), name=ref(''),category=ref('other'),description=ref(''),files=ref<File[]>([])
const hint=computed(()=>props.user.email?.replace(/^(.{1,2})[^@]*@/,'$1***@')||props.user.phone_e164?.replace(/^(.{3}).*(.{4})$/,'$1****$2')||'—')
const social=useSocial()
const options=computed(()=>['profile',...(social.value.length&&props.user.email?['socialSettings']:[]),'feedbackForm','logout'].map(key=>({
 key, label:()=>h('span',{'data-testid':'account-'+key+'-option'},t(key))
})))
function open(key:string){
 if(key==='logout'){emit('logout');return}
 name.value=props.user.display_name;mode.value=key;description.value=error.value='';category.value='other';files.value=[]
}
const invalid=computed(()=>files.value.some(f=>!['image/png','image/jpeg'].includes(f.type)||!f.size||f.size>10485760))
function submit(){
 void run(async()=>{
 if(mode.value==='profile'){
  emit('updated',await session.api<Profile>('ranch','/me','PATCH',{display_name:name.value.trim()}))
  toast.success(t('saved'))
 }else{
  const attachments=[]
  for(const f of files.value)attachments.push(await uploadMedia(f,meta=>session.api('ranch','/me/feedback-uploads','POST',{...meta,content_type:f.type}),async(upload_id,completion_token)=>({upload_id,completion_token})))
  await session.api('ranch','/me/feedback','POST',{attachments,message:description.value.trim(),category:category.value,locale:locale.value})
  toast.success(t('feedbackOK'))
 }
 mode.value=''
 })
}
</script>
<template>
 <NDropdown :options="options" trigger="click" @select="open">
 <button data-testid="account-menu-btn" class="account cluster link" :aria-label="t('profile')" :title="hint">
 <b>{{ (user.display_name||hint).slice(0,1).toUpperCase() }}</b><span>{{user.display_name||hint}}<small v-if="user.display_name">{{hint}}</small></span><IconGlyph name="chevronDown" :size="15" class="account-chevron" /></button>
 </NDropdown>
 <LinkedAccounts v-if="mode==='socialSettings'&&user.email" :email="user.email" :providers="social" @close="mode=''"/>
 <PanelDialog v-else-if="mode" submit-test-id="account-submit-btn" :title="t(mode)" action="save" :error="error" :busy="busy" :disabled="mode==='profile'?!name.trim()||name===user.display_name:!description.trim()||invalid"
 :dirty="mode==='profile'?name!==user.display_name:!!description||files.length>0||category!=='other'" @cancel="mode=''" @submit="submit">
 <NForm label-placement="top" :show-feedback="false" class="m-form-grid" @submit.prevent="submit">
 <template v-if="mode==='profile'">
 <div class="span-all">{{user.email}} {{user.phone_e164}}</div>
 <NFormItem :label="t('displayName')" class="span-all" required>
   <NInput v-model:value="name" clearable :maxlength="80" :input-props="inputTestAttrs('profile-display-name-input', { required: true, 'aria-label': t('displayName') })" />
 </NFormItem>
 </template>
 <template v-else>
 <NFormItem :label="t('category')" class="span-all"><Choice data-testid="feedback-category-select" v-model="category" :items="['bug','hardware','feature','ux','other']"/></NFormItem>
 <NFormItem :label="t('feedbackText')" class="span-all" required>
   <NInput v-model:value="description" type="textarea" :rows="5" :maxlength="4000" :input-props="inputTestAttrs('feedback-text-input', { required: true, 'aria-label': t('feedbackText') })" />
 </NFormItem>
 <div class="span-all" :class="{error:invalid}">{{t('screens')}}<DropFile multiple accept="image/jpeg,image/png" :disabled="busy" @files="files=$event"/></div>
 </template></NForm>
 </PanelDialog>
</template>
<style scoped>.account b{display:grid;place-items:center;border-radius:50%;width:34px;height:34px;background:var(--action-primary);color:var(--action-text)}.account span{text-align:left;max-width:170px;text-overflow:ellipsis;overflow:hidden}.account small{display:block;font-weight:400}.account-chevron{color:var(--text-secondary)}@media(max-width:760px){.account span{display:none}}</style>
