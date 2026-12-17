<script setup lang="ts">
import RowActions from './RowActions.vue'
import PageActions from './PageActions.vue'
import Choice from "./Choice.vue"
import CopyValue from './CopyValue.vue'
import DropFile from './DropFile.vue'
import { computed, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRoute } from 'vue-router'
import { useAdmin, useOperation, useList, products, registryStates, type Binding } from './admin/admin'
import { blankRegistration, checkRow, columns, readRegistryCSV, type Registration } from './admin/registry'
import ListFrame from './admin/ListFrame.vue'
import PanelDialog from './ranch/PanelDialog.vue'
import UnbindDialog from './admin/UnbindDialog.vue'
import { saveFile } from './ranch/media'

interface Entry extends Registration {
  lifecycle_status: string; ranch_name: string|null; ranch_id: string|null; device_id: string|null; created_at: string
}
const { t } = useI18n()
const { can, api, date } = useAdmin()
const bound=ref('')
const issues=ref<ReturnType<typeof readRegistryCSV>['errors']>([])
function errorsCSV(){
 const lines=issues.value.map(e=>[String(e.row),e.sn,t(e.reason)].map(v=>'"'+(/^[=+@\-]/.test(v)?"'":"")+v.replaceAll('"','""')+'"').join(','))
 saveFile(new Blob(['\ufeffrow,sn,reason\r\n'+lines.join('\r\n')],{type:'text/csv'}),'errors.csv')
}
const q = ref(''), product = ref(''), status = ref('')
const ranch = ref(String(useRoute().query.ranch_id ?? ''))
const path = '/device-registry'
const { list,busy,error,notice,search,change } = useList<Entry>(path,() => ({
  bound:bound.value,q:q.value.trim(),product_type:product.value,lifecycle_status:status.value,ranch_id:ranch.value.trim(),
}))
const { run, busy: saving, error: problem } = useOperation()
const modal = ref('')
const binding = ref<Binding>()
const form = ref(blankRegistration())
const state = ref('')
const selected = ref<Entry>()
const items = ref<Registration[]>([])
const fileError = ref('')
const reading = ref(false)
const disabled = computed(() => reading.value || (modal.value==='csvImport' ? !items.value.length||!!issues.value.length
  : modal.value==='registryCreate' ? !!checkRow(form.value) : false))
function open(mode: string,row?:Entry) {
  problem.value = fileError.value = notice.value = ''
  items.value = [];issues.value=[]
  selected.value = row
  form.value = row ? {...row, notes:row.notes ?? ''} : blankRegistration()
  state.value = row?.lifecycle_status ?? 'factory'
  modal.value = mode
}
function templateFile() {
  saveFile(new Blob(['\uFEFF',columns.join(',')+'\r\n'],{type:'text/csv;charset=utf-8'}),'moxton-registry.csv')
}
async function readCSV([file]:File[]) {
  items.value = [];issues.value=[]
  fileError.value = problem.value = ''
  if (!file) return
  reading.value = true
  try {
    if (file.size>2*1024*1024) throw new Error('csvError')
    const result = readRegistryCSV(new TextDecoder('utf-8',{fatal:true}).decode(await file.arrayBuffer()));items.value=result.validRows;issues.value=result.errors
  } catch (e) {
    const [key,index] = e instanceof Error ? e.message.split(':') : []
    fileError.value = index && /^\d+$/.test(index) ? t('csvRow',{n:index})+' · '+t(key) : t('csvError')
  } finally { reading.value = false }
}
function submit() {
  void run(async () => {
    if (modal.value==='registryEdit') {
      await api(path+'/'+encodeURIComponent(form.value.device_sn),'PATCH',{lifecycle_status:state.value,notes:form.value.notes.trim() || null})
      await change()
      notice.value = t('saved')
    } else {
      const data = modal.value==='csvImport' ? {items:items.value} : form.value
      const result = await api<{items:Entry[]}>(path,'POST',data)
      await change()
      notice.value = t('imported',{n:result.items.length})
    }
    modal.value = ''
  })
}
function unbound() {
  binding.value = undefined
  notice.value = t('unboundDone')
  void change()
}
</script>
<template>
  <PageActions :busy="busy" @refresh="change()"><button v-if="can('importRegistry')" type="button" class="btn primary" :disabled="busy" @click="open('registryCreate')">{{ t('registryCreate') }}</button></PageActions>
  <section class="card">
    <form class="toolbar" @submit.prevent="search">
      <input v-model="q" class="field" type="search" :aria-label="t('searchHint')" :placeholder="t('searchHint')" maxlength="128">
      <Choice v-model="product" :items="products" empty="allTypes" :aria-label="t('product')" />
      <Choice v-model="status" :items="registryStates" empty="allStatus" :aria-label="t('state')" />
      <Choice v-model="bound" empty="boundState" :items="[{id:'true',name:t('bound')},{id:'false',name:t('free')}]" :aria-label="t('boundState')"/>
      <button v-if="ranch" type="button" class="btn" @click="ranch='';search()">{{t('ranchName')}} · {{ranch.slice(0,8)}} ×</button>
      <button class="btn" :disabled="busy">{{ t('search') }}</button>
      <div v-if="can('importRegistry')" class="cluster push">
        <button type="button" class="btn" :disabled="busy" @click="open('csvImport')">{{ t('csvImport') }}</button>

      </div>
    </form>
    <p class="hint">{{t('lifecycle')}}</p>
    <ListFrame :filtered="!!(q||bound||product||status||ranch)" @clear="q=bound=product=status=ranch='';search()" :list="list" :busy="busy" :error="error" :notice="notice" @change="change">
      <table>
        <thead><tr><th v-for="key in ['sn','product','model','batchCode','state','owner','actions']" :key="key">{{ t(key) }}</th></tr></thead>
        <tbody><tr v-for="d in list.items" :key="d.device_sn">
          <td><b class="mono"><CopyValue :value="d.device_sn"/></b></td><td>{{ t(d.product_type) }}</td>
          <td>{{ d.hardware_model || '—' }}</td><td>{{ d.batch_code || '—' }}</td>
          <td><span class="badge" :class="d.lifecycle_status">{{ t(d.lifecycle_status) }}</span></td>
          <td><router-link v-if="d.ranch_id" :to="{path:'/admin/ranches',query:{ranch:d.ranch_id}}">{{ d.ranch_name }}</router-link><small v-else>{{ t('free') }}</small></td>
          <td>
            <button class="text-btn" @click="open(can('updateRegistry')?'registryEdit':'details',d)">{{ t(can('updateRegistry')?'registryEdit':'details') }}</button>
            <RowActions v-if="d.device_id && can('unbindDevice')" :items="['unbind']" :danger="['unbind']"
              @select="binding={device_sn:d.device_sn,device_id:d.device_id!,ranch_name:d.ranch_name!}"/>
          </td>
        </tr></tbody>
      </table>
    </ListFrame>
  </section>
  <UnbindDialog v-if="binding" :binding="binding" @cancel="binding=undefined" @done="unbound" />
  <PanelDialog v-if="modal" :wide="modal==='csvImport'" :title="t(modal)" :busy="saving || reading" :error="problem" :disabled="disabled"
    :action="modal==='details'?undefined:modal==='registryEdit'?'save':modal" @cancel="modal=''" @submit="submit">
    <template v-if="modal==='csvImport'">
      <p>{{ t('csvHelp') }}</p>
      <p>{{t('csvSpec')}}</p>
      <DropFile accept=".csv,text/csv" :disabled="reading||saving" @files="readCSV"/>
      <div class="split">
        <button type="button" class="text-btn" @click="templateFile">{{ t('csvTemplate') }}</button></div>
      <p v-if="fileError" class="alert" role="alert">{{ fileError }}</p>
      <h3 v-if="items.length||issues.length">{{t('csvSummary',{n:items.length+issues.length,ok:items.length,bad:issues.length})}}</h3>
      <div v-if="issues.length" class="alert" role="alert"><button type="button" class="text-btn" @click="errorsCSV">{{t('csvDownload')}}</button>
      <p v-for="e in issues" :key="e.row">{{t('csvRow',{n:e.row})}} · {{e.sn}} · {{t(e.reason)}}</p></div>
      <template v-if="items.length">
        <div class="table-wrap"><table><thead><tr><th v-for="key in ['sn','product','model','batchCode','notes']" :key="key">{{ t(key) }}</th></tr></thead>
          <tbody><tr v-for="item in items" :key="item.device_sn"><td>{{ item.device_sn }}</td><td>{{ t(item.product_type) }}</td><td>{{ item.hardware_model }}</td><td>{{ item.batch_code }}</td><td>{{ item.notes }}</td></tr></tbody>
        </table></div>
      </template>
    </template>
    <div v-else-if="modal==='registryCreate'" class="fields">
      <label>{{ t('sn') }}<input v-model="form.device_sn" required maxlength="128"></label>
      <label>{{ t('product') }}<Choice v-model="form.product_type" :items="products"/></label>
      <label class="span-all">{{ t('publicKey') }}<input v-model.trim="form.public_key_b64" required placeholder="Base64"></label>
      <small v-if="form.device_sn && checkRow(form) && (form.public_key_b64 || checkRow(form)==='invalidSN')" class="span-all error">{{ t(checkRow(form)) }}</small>
      <label>{{ t('model') }}<input v-model.trim="form.hardware_model" maxlength="64"></label>
      <label>{{ t('batchCode') }}<input v-model.trim="form.batch_code" maxlength="64"></label>
      <label class="span-all">{{ t('notes') }}<textarea v-model="form.notes" rows="3" maxlength="500"></textarea></label>
    </div>
    <template v-else-if="selected">
      <router-link v-if="can('listAuditLogs')" :to="{path:'/admin/settings',query:{tab:'audit',target_id:selected.device_sn}}">{{t('audit')}} ↗</router-link>
      <p class="hint">{{t('lifecycle')}}</p><dl class="detail-list">
        <dt>{{ t('sn') }}</dt><dd><CopyValue :value="selected.device_sn"/></dd>
        <dt>{{ t('publicKey') }}</dt><dd class="mono"><CopyValue :value="selected.public_key_b64"/></dd>
        <dt>{{ t('created') }}</dt><dd>{{ date(selected.created_at) }}</dd>
      </dl>
      <div class="fields">
        <label class="span-all">{{ t('state') }}<Choice v-model="state" :items="registryStates" :disabled="modal==='details'" /></label>
        <label class="span-all">{{ t('notes') }}<textarea v-model="form.notes" rows="4" maxlength="500" :readonly="modal==='details'"></textarea></label>
      </div>
      <p v-if="modal==='registryEdit'" class="muted">{{ t('registryHint') }}</p>
    </template>
  </PanelDialog>
</template>
