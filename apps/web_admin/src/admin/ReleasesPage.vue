<script setup lang="ts">
import RowActions from '../RowActions.vue'
import PageActions from '../PageActions.vue'
import CopyValue from '../CopyValue.vue'
import DropFile from '../DropFile.vue'
import Choice from '../Choice.vue'
import {NProgress} from 'naive-ui'
import { computed, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { publicApi } from '../session'
import PanelDialog from '../ranch/PanelDialog.vue'
import { uploadMedia } from '../ranch/media'
import { useAdmin, useOperation } from './admin'
import { useHistory,publishAction,publicationStatus,type Publication } from './publishing'
import ListFrame from './ListFrame.vue'

interface Release extends Publication {
  force_update:boolean; android_download_url:string; android_sha256:string; ios_store_url:string
  release_notes_zh:string; release_notes_en:string; has_private_apk:boolean
}
const { t }=useI18n()
const path='/app-releases'
const { api, can,date }=useAdmin()
const { items,active,list,page,notice,busy,error,load }=useHistory<Release>(path)
const {run,error:problem,busy:saving}=useOperation()
const mode=ref('')
const selected=ref<Release>()
const source=ref('releaseFile'),privateAPK=computed(()=>source.value==='releaseFile')
const confirmed=ref(''),percent=ref(-1),bytes=ref('')
const https=(value:string)=>{try{const u=new URL(value);return value.startsWith('https://')&&!!u.hostname&&!u.username&&!u.password}catch{return false}}
const validHash=computed(()=>/^[a-fA-F0-9]{64}$/.test(hash.value))
const validVersion=computed(()=>/^[a-zA-Z0-9][a-zA-Z0-9._+-]*$/.test(form.value.version))
const invalid=computed(()=>duplicate.value||!validVersion.value||!https(form.value.ios_store_url)||(privateAPK.value?!validAPK.value:!validHash.value||!https(link.value)))
function progress(p:number,loaded:number,total:number){percent.value=p;bytes.value=(loaded/1048576).toFixed(1)+' / '+(total/1048576).toFixed(1)+' MB'}
const file=ref<File>()
const blank=()=>({version:'',force_update:false,ios_store_url:'',release_notes_zh:'',release_notes_en:''})
const form=ref(blank()), hash=ref(''), link=ref('')
const duplicate=computed(()=>items.value.some(r=>r.version===form.value.version))
const validAPK=computed(()=>file.value && /\.apk$/i.test(file.value.name) && file.value.size>0 && file.value.size<=536870912)
function open(action:string,r?:Release) {
  problem.value=notice.value=hash.value=link.value=''
  form.value=blank()
  selected.value=r
  source.value='releaseFile';confirmed.value='';percent.value=-1
  file.value=undefined
  mode.value=action
}

function submit() {
  if(mode.value==='createRelease'?invalid.value:selected.value?.force_update&&confirmed.value!==selected.value.version)return
  void run(async()=>{
    percent.value=-1
    const create=mode.value==='createRelease'
    if (!create) await api(path+'/'+selected.value!.id+'/activate','POST')
    else {
      const body={...form.value}
      if (privateAPK.value) {
        const content_type='application/vnd.android.package-archive'
        let sha=''
        await uploadMedia(file.value!,metadata=>{
          sha=metadata.sha256
          return api(path+'/apk-uploads','POST',{content_type,...metadata})
        },(upload_id,completion_token)=>api(path,'POST',{...body,android_sha256:sha,apk_upload:{upload_id,completion_token}}),progress)
      } else {
        await api(path,'POST',{...body,android_sha256:hash.value.toLowerCase(),android_download_url:link.value})
      }
    }
    file.value=undefined
    mode.value=''
    notice.value=t(create?'createdVersion':'activeDone')
    await load()
  })
}
function download() {
  void run(async()=>{
    const app=await publicApi<{latest_version:string; android_download_url:string;android_sha256:string}>('ranch','/system/app-version')
    if (app.latest_version!==active.value?.version || app.android_sha256!==active.value.android_sha256 || !app.android_download_url.startsWith('https://')) {
      problem.value='currentChanged'
      return
    }
    const a=document.createElement('a')
    a.rel='noreferrer noopener'
    a.target='_blank'
    a.href=app.android_download_url
    a.click()
  })
}
</script>
<template>
  <PageActions :busy="busy||saving" @refresh="load(page)"><button v-if="can('createRelease')" class="btn primary" :disabled="busy || saving" @click="open('createRelease')">{{ t('createRelease') }}</button></PageActions>
  <section class="card">
    <div class="ops-summary split">
      <div><small>{{ t('activeVersion') }}</small><div><b>{{ active?.version ?? t(busy?'loading':'fallbackVersion') }}</b>
        <span v-if="active" class="tagged ml-3">{{ t(active.force_update?'forceUpdate':'optionalUpdate') }}</span></div></div>
      <div class="cluster">
        <button v-if="active" class="btn" :disabled="saving || busy" @click="download">{{ t('downloadApk') }}</button>

      </div>
    </div>
    <p v-if="problem && !mode" class="alert" role="alert">{{ t(problem) }}</p>
    <ListFrame :list="list" :error="error" :busy="busy" :notice="notice" @change="page=$event">
      <table>
        <thead><tr><th v-for="k in ['version','publishing','sourceType','updatePolicy','activatedAt','actions']" :key="k">{{ t(k) }}</th></tr></thead>
        <tbody><tr v-for="r in list.items" :key="r.id">
          <td><b>{{ r.version }}</b></td><td><span class="badge" :class="{active:r.is_active}">{{ t(publicationStatus(r)) }}</span></td>
          <td>{{ t(r.has_private_apk?'releaseFile':'releaseLink') }}</td><td>{{ t(r.force_update?'forceUpdate':'optionalUpdate') }}</td>
          <td>{{ date(r.published_at) }}</td>
          <td><button class="text-btn" @click="open('details',r)">{{ t('details') }}</button>
            <RowActions v-if="can('activateRelease') && !r.is_active" :items="[publishAction(r)]" :danger="['rollback']" :disabled="saving||busy" @select="open(publishAction(r),r)"/></td>
        </tr></tbody>
      </table>
    </ListFrame>
  </section>
  <PanelDialog v-if="mode==='createRelease'" wide :title="t(mode)" :busy="saving" :error="problem" :action="mode"
    :disabled="invalid" @submit="submit" @cancel="mode='';file=undefined">
    <fieldset class="fields" :disabled="saving">
      <label>{{ t('version') }}<input v-model.trim="form.version" required maxlength="64"></label>
      <label class="checkline"><input v-model="form.force_update" type="checkbox">{{ t('forceUpdate') }}</label>
      <small v-if="duplicate" class="span-all error">{{ t('duplicateVersion') }}</small>
      <label>{{ t('sourceType') }}<Choice v-model="source" :items="['releaseFile','releaseLink']" :disabled="saving"/></label>
      <label>{{ t('iosLink') }}<input v-model.trim="form.ios_store_url" required placeholder="https://"></label>
      <small v-if="form.version&&!validVersion" class="span-all error">{{t('badVersion')}}</small>
      <small v-if="(form.ios_store_url&&!https(form.ios_store_url))||(!privateAPK&&link&&!https(link))" class="span-all error">{{t('badLink')}}</small>
      <small v-if="!privateAPK&&hash&&!validHash" class="span-all error">{{t('badHash')}}</small>
      <template v-if="privateAPK">
       <div v-if="saving&&percent>=0" class="span-all">{{bytes}}<NProgress type="line" :percentage="percent"/></div>
        <label class="span-all">{{ t('releaseFile') }}<DropFile accept=".apk" :disabled="saving" @files="file=$event[0]"/></label>
        <small class="span-all" :class="{error:file && !validAPK}">{{t(!saving?'fileHint':percent<0?'hashStage':'uploadStage')}} {{file?(file.size/1048576).toFixed(2)+' MB':''}}</small>
      </template>
      <template v-else>
        <label class="span-all">{{ t('apkLink') }}<input v-model.trim="link" required placeholder="https://"></label>
        <label class="span-all">SHA-256<input v-model.trim="hash" class="mono" required></label>
      </template>
      <label>{{ t('notesZh') }}<textarea v-model="form.release_notes_zh" rows="5"></textarea></label>
      <label>{{ t('notesEn') }}<textarea v-model="form.release_notes_en" rows="5"></textarea></label>
    </fieldset>
  </PanelDialog>
  <PanelDialog v-else-if="mode && selected" :title="t(mode)+' · '+selected.version" :busy="saving" :error="problem"
    :action="mode==='details'?undefined:mode" wide :danger="mode==='rollback'||selected.force_update" :disabled="selected.force_update&&confirmed!==selected.version" @submit="submit" @cancel="mode=''">
    <template v-if="mode!=='details'">
    <p class="hint">{{t('activationHint')}}</p>
    <div class="fields"><section v-for="(r,i) in [active,selected]" :key="i" class="hint">
      <h3>{{t(i?'targetRelease':'activeVersion')}} · {{r?.version??t('fallbackVersion')}}</h3>
      <template v-if="r">{{t(r.force_update?'forceUpdate':'optionalUpdate')}} · {{t(r.has_private_apk?'releaseFile':'releaseLink')}}<p>SHA-256 · {{r.android_sha256.slice(0,8)}}…{{r.android_sha256.slice(-8)}}</p>iOS · {{r.ios_store_url}}</template>
    </section></div>
    <p v-if="selected.force_update" class="hint risk"><label>{{t('dangerRelease',{v:selected.version})}} <input v-model="confirmed" class="field" autocomplete="off" :aria-label="t('targetRelease')" @paste.prevent></label></p>
    </template>
    <dl class="detail-list">
      <dt>{{ t('updatePolicy') }}</dt><dd>{{ t(selected.force_update?'forceUpdate':'optionalUpdate') }}</dd>
      <dt>{{ t('apkLink') }}</dt><dd><span v-if="selected.has_private_apk">{{t('releaseFile')}}</span><CopyValue v-else :value="selected.android_download_url"/></dd>
      <dt>SHA-256</dt><dd class="mono"><CopyValue :value="selected.android_sha256"/></dd>
      <dt>{{ t('iosLink') }}</dt><dd><CopyValue :value="selected.ios_store_url"/></dd>
      <dt>{{ t('notesZh') }}</dt><dd class="readable">{{ selected.release_notes_zh || '—' }}</dd>
      <dt>{{ t('notesEn') }}</dt><dd class="readable">{{ selected.release_notes_en || '—' }}</dd>
      <dt>{{ t('created') }}</dt><dd>{{ date(selected.created_at) }}</dd>
      <dt>{{ t('activatedBy') }}</dt><dd>{{ selected.published_by_name||selected.published_by?.slice(0,8) }}</dd>
    </dl>
  </PanelDialog>
</template>
