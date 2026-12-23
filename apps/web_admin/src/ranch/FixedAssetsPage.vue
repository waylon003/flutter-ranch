<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import PageActions from '../PageActions.vue'
import Choice from '../Choice.vue'
import EmptyState from '../EmptyState.vue'
import PanelDialog from './PanelDialog.vue'
import RowActions from '../RowActions.vue'
import { useRanch, useAction, type Zone } from './workspace'

interface FixedAsset {
  id: string; client_uuid: string | null; asset_group: string; sub_type: string; name: string; identifier: string
  zone_id: string | null; status: string; purchase_date: string | null; purchase_cost?: number | null
  meter_type: string; meter_reading: number | null; photos: unknown[]; extra_json: Record<string, unknown>; version: number
}
interface AssetInput { asset_group:string;sub_type:string;name:string;identifier:string;zone_id:string|null;status:string;purchase_date:string|null;purchase_cost:number|null;meter_type:string;meter_reading:number|null;photos:unknown[];extra_json:Record<string,unknown> }
const { t } = useI18n()
const { api, apiV2, canAdminAssets, canOperateAssets, canReadAssets, effectivePerms } = useRanch()
const canSeeCost = computed(() => effectivePerms?.finance?.sensitive === true)
const { busy, error, run } = useAction()
const assets = ref<FixedAsset[]>([]), zones = ref<Zone[]>([])
const groupFilter = ref(''), statusFilter = ref(''), modal = ref(''), selected = ref<FixedAsset>()
const filtered = computed(() => assets.value.filter(a => (!groupFilter.value || a.asset_group === groupFilter.value) && (!statusFilter.value || a.status === statusFilter.value)))
const blank = ():AssetInput => ({ asset_group:'EQUIPMENT',sub_type:'',name:'',identifier:'',zone_id:null,status:'ACTIVE',purchase_date:null,purchase_cost:null,meter_type:'NONE',meter_reading:null,photos:[],extra_json:{} })
const form = ref<AssetInput>(blank()), issue = ref({notes:'', photos:[] as string[]})
async function loadData(){[assets.value,zones.value]=await Promise.all([apiV2<FixedAsset[]>('/fixed-assets'),api<Zone[]>('/zones')])}
async function refresh(){await run(loadData)}
function edit(asset?:FixedAsset){selected.value=asset;form.value=asset?{asset_group:asset.asset_group,sub_type:asset.sub_type,name:asset.name,identifier:asset.identifier,zone_id:asset.zone_id,status:asset.status,purchase_date:asset.purchase_date,purchase_cost:asset.purchase_cost??null,meter_type:asset.meter_type,meter_reading:asset.meter_reading,photos:asset.photos,extra_json:asset.extra_json}:{...blank()};error.value='';modal.value=asset?'edit':'create'}
async function save(){const payload={...form.value,...(canSeeCost.value?{}:{purchase_cost:undefined})};await run(async()=>{if(selected.value)await apiV2('/fixed-assets/'+selected.value.id,'PATCH',{...payload,version:selected.value.version});else await apiV2('/fixed-assets','POST',{...payload,client_uuid:crypto.randomUUID()});modal.value='';await loadData()})}
function remove(asset:FixedAsset){selected.value=asset;error.value='';modal.value='delete'}
async function confirmRemove(){await run(async()=>{await apiV2('/fixed-assets/'+selected.value!.id+'?version='+selected.value!.version,'DELETE');modal.value='';await loadData()})}
function report(asset:FixedAsset){selected.value=asset;issue.value={notes:'',photos:[]};error.value='';modal.value='issue'}
async function submitIssue(){await run(async()=>{await apiV2('/fixed-assets/'+selected.value!.id+'/report-issue','POST',{version:selected.value!.version,notes:issue.value.notes,photos:issue.value.photos});modal.value='';await loadData()})}
onMounted(refresh)
</script>
<template>
  <PageActions :busy="busy" @refresh="refresh"><button v-if="canAdminAssets" class="btn primary" :disabled="busy" @click="edit()">{{t('assetCreate')}}</button></PageActions>
  <section v-if="canReadAssets" class="card">
    <div class="toolbar"><Choice v-model="groupFilter" :items="['BUILDING','VEHICLE','STRUCTURE','PLANT','EQUIPMENT']" prefix="assetGroup_" empty="allAssetGroups"/><Choice v-model="statusFilter" :items="['ACTIVE','MAINTENANCE','BROKEN','DISPOSED']" prefix="assetStatus_" empty="allStatus"/></div>
    <p v-if="error&&!modal" role="alert" class="alert">{{t(error)}}</p>
    <div class="table-wrap" :aria-busy="busy"><table><thead><tr><th>{{t('assetName')}}</th><th>{{t('assetGroup')}}</th><th>{{t('identifier')}}</th><th>{{t('zones')}}</th><th>{{t('status')}}</th><th>{{t('meterReading')}}</th><th v-if="canSeeCost">{{t('purchaseCost')}}</th><th>{{t('actions')}}</th></tr></thead><tbody><tr v-for="asset in filtered" :key="asset.id"><td><b>{{asset.name}}</b><div class="muted">{{asset.sub_type}}</div></td><td>{{t('assetGroup_'+asset.asset_group)}}</td><td>{{asset.identifier||'—'}}</td><td>{{zones.find(z=>z.id===asset.zone_id)?.name??'—'}}</td><td><span class="badge" :class="asset.status.toLowerCase()">{{t('assetStatus_'+asset.status)}}</span></td><td>{{asset.meter_reading??'—'}} {{asset.meter_type==='NONE'?'':asset.meter_type}}</td><td v-if="canSeeCost">{{asset.purchase_cost==null?'—':asset.purchase_cost.toLocaleString(undefined,{style:'currency',currency:'AUD'})}}</td><td><button v-if="canOperateAssets&&asset.status!=='DISPOSED'" class="text-btn" :disabled="busy" @click="report(asset)">{{t('reportIssue')}}</button><RowActions v-if="canAdminAssets" :items="['edit','remove']" :disabled="busy" @select="key=>key==='edit'?edit(asset):remove(asset)"/></td></tr></tbody></table></div>
    <EmptyState v-if="!filtered.length" :filtered="!!(groupFilter||statusFilter)" :busy="busy" @clear="groupFilter=statusFilter=''"/>
  </section>
  <p v-else class="hint">{{t('denied')}}</p>
  <PanelDialog v-if="modal==='create'||modal==='edit'" :title="t(modal==='create'?'assetCreate':'assetEdit')" :busy="busy" :error="error" action="save" @submit="save" @cancel="modal=''">
    <div class="fields"><label>{{t('assetName')}}<input v-model.trim="form.name" maxlength="100" required></label><label>{{t('assetGroup')}}<Choice v-model="form.asset_group" :items="['BUILDING','VEHICLE','STRUCTURE','PLANT','EQUIPMENT']" prefix="assetGroup_"/></label><label>{{t('assetSubType')}}<input v-model.trim="form.sub_type" maxlength="40"></label><label>{{t('identifier')}}<input v-model.trim="form.identifier" maxlength="64"></label><label>{{t('zones')}}<Choice v-model="form.zone_id" :items="zones" empty="unassigned" nullable/></label><label>{{t('status')}}<Choice v-model="form.status" :items="['ACTIVE','MAINTENANCE','BROKEN','DISPOSED']" prefix="assetStatus_"/></label><label>{{t('purchaseDate')}}<input v-model="form.purchase_date" type="date"></label><label v-if="canSeeCost">{{t('purchaseCost')}}<input v-model.number="form.purchase_cost" type="number" min="0" step="0.01"></label><label>{{t('meterType')}}<Choice v-model="form.meter_type" :items="['NONE','KM','HOURS']" raw/></label><label>{{t('meterReading')}}<input v-model.number="form.meter_reading" type="number" min="0" step="0.01"></label></div>
  </PanelDialog>
  <PanelDialog v-else-if="modal==='delete'" :title="t('assetDelete')" :busy="busy" :error="error" action="remove" danger @submit="confirmRemove" @cancel="modal=''">{{t('assetDeleteHint',{name:selected?.name})}}</PanelDialog>
  <PanelDialog v-else-if="modal==='issue'" :title="t('reportIssue')" :busy="busy" :error="error" action="reportIssue" @submit="submitIssue" @cancel="modal=''"> <b>{{selected?.name}}</b><label class="issue-notes">{{t('issueNotes')}}<textarea v-model="issue.notes" maxlength="2000" required></textarea></label><p class="hint">{{t('issuePhotoWebHint')}}</p></PanelDialog>
</template>
