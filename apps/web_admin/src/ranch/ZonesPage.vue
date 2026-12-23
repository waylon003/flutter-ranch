<script setup lang="ts">
import { onUnmounted,computed, nextTick, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import {useDirty} from '../guard'
import BoundaryMap from './BoundaryMap.vue'
import { area, boundaryIssue } from './geometry'
import { zoneColorMap } from './zoneColors'
import { useRanch, useAction, type Device,type Enterprise,type Flock,type Point, type Zone } from './workspace'
import PanelDialog from './PanelDialog.vue'
import IconGlyph from './IconGlyph.vue'

const { t, locale } = useI18n()
const { api, apiV2, maintain, ranch } = useRanch()
const { run, busy, error } = useAction()
const filter=ref(''), devices=ref<Device[]>([]),flocks=ref<Flock[]>([])
const redo=ref<Point[][]>([])
function undoChange(reverse=false){
 if(!editing.value||busy.value)return
 const source=reverse?redo:history,target=reverse?history:redo
 if(source.value.length){target.value.push(points.value);points.value=source.value.pop()!}
}
function shortcut(e:KeyboardEvent){
 if(editing.value&&!(e.target instanceof HTMLInputElement)&&(e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='z'){e.preventDefault();undoChange(e.shiftKey)}
}
onMounted(()=>window.addEventListener('keydown',shortcut))
onUnmounted(()=>window.removeEventListener('keydown',shortcut))
const zones = ref<Zone[]>([]), enterprises = ref<Enterprise[]>([])
const selected = ref<Zone>()
const editing = ref(false)
const removing = ref(false)
const name = ref('')
const areaHa = ref<number | null>(null), landUse = ref('PASTURE'), enterpriseId = ref<string | null>(null)
const points = ref<Point[]>([])
const history = ref<Point[][]>([])
const map = ref<InstanceType<typeof BoundaryMap>>()
const drawer = ref(matchMedia('(min-width: 680px)').matches)
const others = computed(() => zones.value.filter(z => z.id !== selected.value?.id))
const zoneColors = computed(() => zoneColorMap(zones.value))
const deviceCounts = computed(() => {
  const counts: Record<string, number> = {}
  for (const device of devices.value) {
    if (device.zone_id) counts[device.zone_id] = (counts[device.zone_id] ?? 0) + 1
  }
  return counts
})
const home: Point = [ranch.longitude ?? 133.7751, ranch.latitude ?? -25.2744]
const issue = computed(() => boundaryIssue(points.value))
const sqm = computed(() => area(points.value))
const number = (n: number) => n.toLocaleString(locale.value, { maximumFractionDigits: 3 })
const original = () => selected.value?.boundary_geojson?.coordinates[0].slice(0, -1) ?? []

const check=useDirty(()=>editing.value&&(name.value!==(selected.value?.name??'')||JSON.stringify(points.value)!==JSON.stringify(original())))
async function cancel(){if(await check())choose(selected.value??zones.value[0])}
function choose(zone?: Zone, edit = false, showDrawer = !edit) {
  error.value = ''
  selected.value = zone
  editing.value = edit
  name.value = zone?.name ?? ''
  areaHa.value = zone?.area_ha ?? null
  landUse.value = zone?.land_use ?? 'PASTURE'
  enterpriseId.value = zone?.enterprise_id ?? null
  points.value = original()
  redo.value=[];history.value = []
  drawer.value = showDrawer
  void nextTick(() => map.value?.fit())
}
function change(next: Point[], continuing = false) {
  if (busy.value) return
  if(!continuing){history.value.push(points.value);redo.value=[]}
  points.value = next
}
function save() {
  if (!name.value.trim() || issue.value) return
  void run(async () => {
    const current = selected.value
    const body = {
      name: name.value.trim(), version: current?.version, area_ha: areaHa.value,
      land_use: landUse.value, enterprise_id: enterpriseId.value,
      boundary_geojson: JSON.stringify(original()) === JSON.stringify(points.value) ? undefined
        : points.value.length ? { type: 'Polygon', coordinates: [[...points.value, points.value[0]]] } : null,
    }
    const saved = await api<Zone>(current ? '/zones/' + current.id : '/zones', current ? 'PATCH' : 'POST', body)
    zones.value = current ? zones.value.map(z => z.id === saved.id ? saved : z) : [...zones.value, saved]
    choose(saved)
  })
}
function remove() {
  void run(async () => {
    await api('/zones/' + selected.value!.id, 'DELETE')
    zones.value = others.value
    removing.value = false
    choose(zones.value[0])
  })
}
onMounted(() => run(async () => {
  ;[zones.value,devices.value,flocks.value]=await Promise.all([api<Zone[]>('/zones'),api<Device[]>('/devices'),api<Flock[]>('/flocks')])
  enterprises.value = await apiV2<Enterprise[]>('/enterprises').catch(() => [])
  choose(zones.value[0], false, drawer.value)
}))
</script>

<template>
  <BoundaryMap ref="map" canvas :drawer="drawer" :selected-zone="selected" :zone-colors="zoneColors"
    :device-counts="deviceCounts" :points="points" :others="others" :home="home"
    :initial-zoom="ranch.longitude != null && ranch.latitude != null ? 15 : 4" :editing="editing && !busy"
    @change="change" @choose="!busy && !editing && choose($event)">
    <template #drawer>
      <button v-if="!drawer && !editing" class="btn float-panel zone-pill" @click="drawer=true">{{ t('zones') }} ({{ zones.length }}) ▾</button>
      <section v-if="drawer" class="float-panel zone-list">
        <div class="split">
          <h2>{{ t('zones') }} · {{ zones.length }}</h2>
          <button v-if="maintain" class="btn primary push" :disabled="busy" @click="choose(undefined,true)"><IconGlyph name="plus"/>{{ t('addZone') }}</button>
          <button class="icon-btn" :aria-label="t('collapse')" @click="drawer=false"><IconGlyph name="collapse"/></button>
        </div>
        <input v-if="zones.length>8" class="field" type="search" v-model="filter" :placeholder="t('zoneName')">
        <div class="zone-scroll">
          <p v-if="!zones.length" class="muted">{{ t(busy ? 'loading' : 'noZones') }}</p>
          <button v-for="z in zones.filter(v=>v.name.toLowerCase().includes(filter.toLowerCase()))" :key="z.id"
            class="zone-choice" :disabled="busy" :aria-pressed="z.id === selected?.id" @click="choose(z)">
            <span class="cluster"><span class="zone-dot" :style="{ background: zoneColors[z.id] }"></span><b>{{ z.name }}</b></span>
            <small class="split">{{ z.boundary_geojson ? number(area(z.boundary_geojson.coordinates[0]) / 10000) + ' ha' : t('noBoundary') }}
              <span class="badge">{{ t('zoneDeviceBadge', { n: deviceCounts[z.id] ?? 0 }) }}</span>
            </small>
          </button>
        </div>
        <div v-if="selected" class="zone-actions">
          <router-link :to="{path:'/ranch/devices',query:{zone_id:selected.id}}">{{t('nav_devices')}} · {{deviceCounts[selected.id]??0}} ↗</router-link>
          <router-link :to="{path:'/ranch/livestock',query:{zone_id:selected.id}}">{{t('flocks')}} · {{flocks.filter(d=>d.zone_id===selected?.id).length}} ↗</router-link>
          <template v-if="maintain">
            <button class="btn" :disabled="busy" @click="choose(selected,true)">{{ t('editZone') }}</button>
            <button class="btn danger" :disabled="busy" @click="error=''; removing=true">{{ t('remove') }}</button>
          </template>
        </div>
      </section>
    </template>
    <template #default="{toggleCoordinate,adding}">
      <p v-if="error && !removing" role="alert" class="alert">{{ t(error) }}</p>
      <section v-if="editing" class="float-panel edit-dock">
        <div class="dock-info">
          <input v-model="name" class="field" maxlength="100" :disabled="busy" :aria-label="t('zoneName')" :placeholder="t('zoneName')">
          <label class="meta-field">{{t('areaHa')}}<input v-model.number="areaHa" class="field" type="number" min="0" step="0.0001" :disabled="busy"></label>
          <label class="meta-field">{{t('landUse')}}<select v-model="landUse" class="field" :disabled="busy"><option v-for="value in ['PASTURE','CROP','FODDER','YARD','OTHER']" :key="value" :value="value">{{t('landUse_'+value)}}</option></select></label>
          <label v-if="enterprises.length" class="meta-field">{{t('enterprise')}}<select v-model="enterpriseId" class="field" :disabled="busy"><option :value="null">{{t('unassigned')}}</option><option v-for="item in enterprises.filter(v=>v.is_active)" :key="item.id" :value="item.id">{{item.name}}</option></select></label>
          <div class="area-pill" :class="{risk:issue}">
            <span v-if="issue" role="alert">{{t(issue)}}</span>
            <template v-else>
              <b>{{ number(sqm/10000) }} ha</b> · {{ number(sqm/10000*(locale==='zh-CN'?15:2.471054)) }} {{ t('areaOther') }}
              <span class="extra-area"> · {{ number(sqm) }} m²</span>
            </template>
            · {{ t('vertices', {n:points.length}) }}
          </div>
        </div>
        <div class="dock-buttons">
          <button v-for="action in ['undo','redo','clearBoundary']" :key="action" class="icon-btn" :class="{danger:action==='clearBoundary'}"
            :aria-label="t(action)" :title="t(action)" :disabled="busy || !(action==='undo'?history:action==='redo'?redo:points).length"
            @click="action==='clearBoundary'?change([]):undoChange(action==='redo')">
            <IconGlyph :name="action"/><span>{{t(action)}}</span>
          </button>
          <button class="btn" :disabled="points.length>=999||busy" :aria-pressed="adding" @click="toggleCoordinate">＋ {{t('coordinate')}}</button>
          <button class="btn push" :disabled="busy" @click="cancel">{{ t('cancel') }}</button>
          <button class="btn primary" :disabled="busy || !name.trim() || !!issue" @click="save">{{ t('save') }}</button>
        </div>
        <small>{{ t('drawTip') }}</small>
      </section>
    </template>
  </BoundaryMap>
  <PanelDialog v-if="removing" :title="t('deleteZone')" :error="error" :busy="busy" danger action="remove"
    @submit="remove" @cancel="removing = false; error = ''">
    {{ t('confirmRemove', { name: selected?.name }) }}
  </PanelDialog>
</template>
<style scoped>
.zone-list,.zone-pill{position:absolute;z-index:1;top:12px;left:12px}
.zone-list{display:flex;flex-direction:column;gap:10px;width:min(280px,100% - 82px);padding:12px;max-height:calc(100% - 24px)}
.zone-list .split{gap:5px}
.zone-list .btn{padding-inline:9px}
.zone-list h2{font-size:15px}
.zone-list .icon-btn,.zone-pill,.zone-list .btn,.edit-dock :is(button,input){min-height:44px}
.zone-list .icon-btn{width:44px}
.zone-scroll{overflow:auto;overscroll-behavior:contain}
.zone-actions{display:grid;grid-template-columns:repeat(2,1fr);gap:6px;border-top:1px solid var(--line)}
.zone-actions a{display:grid;place-items:center;min-height:44px;font-size:13px}
.edit-dock{padding:10px 14px;display:grid;gap:7px;width:min(756px,100%)}
.dock-buttons,.dock-info{display:flex;align-items:center;gap:7px}
.dock-info>.field{flex:1;min-width:100px;width:100%}
.meta-field{display:grid;gap:2px;font-size:11px;color:var(--text-secondary);min-width:90px}.meta-field .field{height:32px;padding:4px 7px}
.area-pill{font-size:13px;padding:6px 10px;border-radius:14px;background:var(--brand-accent-soft);color:var(--accent-text)}
.area-pill.risk{color:var(--danger);background:var(--danger-bg)}
.extra-area{font-size:12px}
.edit-dock .icon-btn{font-size:13px;min-width:44px}
@container (width < 780px){
 .edit-dock .icon-btn span,.extra-area{display:none}
}
@container (width < 680px){
 .zone-list,.zone-pill{top:72px;max-height:calc(100% - 100px)}
 .edit-dock{padding:8px}
 .dock-info{flex-direction:column;align-items:stretch}
 .dock-buttons{gap:3px;flex-wrap:wrap}
 .dock-buttons .btn{padding-inline:7px;font-size:13px}
 .edit-dock small{font-size:12px}
}
</style>
