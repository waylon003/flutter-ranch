<script setup lang="ts">
import RowActions from '../RowActions.vue'
import PageActions from '../PageActions.vue'
import MarkdownText from '../MarkdownText.vue'
import { computed, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import {useDirty} from '../guard'
import PanelDialog from '../ranch/PanelDialog.vue'
import { useAdmin,useOperation } from './admin'
import { useHistory,publishAction,publicationStatus,type Publication } from './publishing'
import ListFrame from './ListFrame.vue'

const langs=['zh-CN','en-AU'] as const
type Lang = typeof langs[number]
type Copy = {locale:Lang; terms_markdown:string; privacy_markdown:string}
type DocumentPair = Publication & Copy & {documents:Copy[]}
const name=(lang:Lang)=>lang==='zh-CN'?'zhDoc':'enDoc'
const { t }=useI18n()
const { api,can,date }=useAdmin()
const path='/legal-documents'
const {items,list,active,error,busy,load,page,notice}=useHistory<DocumentPair>(path,rows=>{
  const index=new Map<string,DocumentPair>()
  for (const row of rows) {
    let pair=index.get(row.version)
    if (!pair) {
      pair={...row,documents:[]}
      index.set(row.version,pair)
    }
    pair.documents.push({locale:row.locale,terms_markdown:row.terms_markdown,privacy_markdown:row.privacy_markdown})
  }
  return [...index.values()]
})
const {run,busy:saving,error:problem}=useOperation()
const mode=ref('')
const version=ref('')
const docs=ref<Copy[]>([])
const editing=computed(()=>mode.value==='createLegal'||mode.value==='completeLanguage')
const valid=computed(()=>/^[a-zA-Z0-9][a-zA-Z0-9._+-]*$/.test(version.value))
const duplicate=computed(()=>mode.value==='createLegal' && items.value.some(item=>item.version===version.value))
const incomplete=computed(()=>docs.value.some(doc=>!doc.terms_markdown.trim() || !doc.privacy_markdown.trim()))
let snapshot=''
const dirty=computed(()=>editing.value&&JSON.stringify([version.value,docs.value])!==snapshot)
useDirty(()=>dirty.value)
const preview=ref(false)
function options(item:DocumentPair){
  const items=can('createLegal')?['cloneDoc']:[]
  if(item.documents.length!==2 && can('createLegal'))items.push('completeLanguage')
  if(item.documents.length===2&&!item.is_active&&can('activateLegal'))items.push(publishAction(item))
  return items
}
function clone(item:DocumentPair){
 open('createLegal')
 docs.value=docs.value.map(d=>({...item.documents.find(x=>x.locale===d.locale)??d}))
}
function open(action:string,item?:DocumentPair) {
  problem.value=notice.value=''
  preview.value=false;mode.value=action
  version.value=item?.version ?? ''
  docs.value=editing.value ? langs.filter(lang=>!item?.documents.some(d=>d.locale===lang))
    .map(locale=>({locale,terms_markdown:'',privacy_markdown:''})) : [...item!.documents].sort((a,b)=>langs.indexOf(a.locale)-langs.indexOf(b.locale))
 snapshot=JSON.stringify([version.value,docs.value])
}
function submit() {
  void run(async()=>{
    if (editing.value) await api(path,'POST',{version:version.value,documents:docs.value})
    else await api(path+'/'+encodeURIComponent(version.value)+'/activate','POST')
    notice.value=t(editing.value?'createdVersion':'activeDone')
    mode.value=''
    await load()
  })
}
</script>
<template>
  <PageActions :busy="busy||saving" @refresh="load(page)"><button v-if="can('createLegal')" class="btn primary" :disabled="busy" @click="open('createLegal')">{{ t('createLegal') }}</button></PageActions>
  <section class="card">
    <div class="ops-summary split">
      <div><small>{{ t('activeVersion') }}</small><div><b>{{ active?.version ?? t(busy?'loading':'fallbackVersion') }}</b></div></div>
      <button v-if="active&&can('createLegal')" class="btn push" @click="clone(active)">{{t('cloneDoc')}}</button>

    </div>
    <ListFrame :list="list" :busy="busy" :error="error" :notice="notice" @change="page=$event">
      <table>
        <thead><tr><th v-for="k in ['version','language','publishing','created','activatedAt','actions']" :key="k">{{ t(k) }}</th></tr></thead>
        <tbody><tr v-for="item in list.items" :key="item.version">
          <td><b>{{ item.version }}</b></td><td><span class="badge" :class="item.documents.length===2?'success':'warning'">{{item.documents.length===2?t('both'):t(item.locale==='zh-CN'?'missingEn':'missingZh')}}</span></td>
          <td><span class="badge" :class="{active:item.is_active}">{{ t(publicationStatus(item)) }}</span></td>
          <td>{{ date(item.created_at) }}</td><td>{{ date(item.published_at) }}<div>{{item.published_by_name}}</div></td>
          <td><button class="text-btn" @click="open('inspectDraft',item)">{{ t('inspectDraft') }}</button>
            <RowActions v-if="options(item).length" :items="options(item)" :danger="['rollback']" @select="key=>key==='cloneDoc'?clone(item):open(key,item)"/></td>
        </tr></tbody>
      </table>
    </ListFrame>
  </section>
  <PanelDialog v-if="mode" wide drawer :dirty="dirty" :title="t(mode)+(mode==='createLegal'?'':' · '+version)" :action="mode==='inspectDraft'?undefined:mode" :error="problem" :busy="saving"
    :danger="mode==='rollback'" :disabled="editing && (duplicate || incomplete || !valid)" @submit="submit" @cancel="mode=''">
    <template v-if="editing">
      <div class="split"><p class="muted">{{t('legalHint')}}</p><button type="button" class="btn" @click="preview=!preview">{{t(preview?'edit':'docPreview')}}</button></div>
      <div class="fields">
        <label class="span-all">{{ t('version') }}<input v-model.trim="version" required :readonly="mode==='completeLanguage'" maxlength="64"><span v-if="version&&!valid" class="error">{{t('badVersion')}}</span></label>
        <small v-if="duplicate" class="span-all error">{{ t('duplicateVersion') }}</small>
        <div v-for="doc in docs" :key="doc.locale" class="fields" :class="{'span-all':docs.length===1}">
          <h2 class="span-all">{{ t(name(doc.locale)) }}</h2>
          <label class="span-all">{{ t('terms') }} · {{ t(name(doc.locale)) }} <small>{{t('chars',{n:doc.terms_markdown.length})}}</small><MarkdownText v-if="preview" :source="doc.terms_markdown"/><textarea v-else v-model="doc.terms_markdown" rows="8" placeholder="Markdown" required maxlength="1000000"></textarea></label>
          <label class="span-all">{{ t('privacy') }} · {{ t(name(doc.locale)) }} <small>{{t('chars',{n:doc.privacy_markdown.length})}}</small><MarkdownText v-if="preview" :source="doc.privacy_markdown"/><textarea v-else v-model="doc.privacy_markdown" rows="8" placeholder="Markdown" required maxlength="1000000"></textarea></label>
        </div>
      </div>
    </template>
    <template v-else>
      <p v-if="mode!=='inspectDraft'" class="hint risk">{{ t('legalAction') }}</p>
      <div class="fields"><div v-for="doc in docs" :key="doc.locale" class="copy-preview">
        <h2>{{ t(name(doc.locale)) }}</h2>
        <h3>{{ t('terms') }}</h3><MarkdownText :source="doc.terms_markdown"/>
        <h3>{{ t('privacy') }}</h3><MarkdownText :source="doc.privacy_markdown"/>
      </div></div>
    </template>
  </PanelDialog>
</template>
