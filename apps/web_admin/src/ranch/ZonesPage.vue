<script setup lang="ts">
import { onUnmounted,computed, nextTick, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import {useDirty} from '../guard'
import BoundaryMap from './BoundaryMap.vue'
import { area, boundaryIssue } from './geometry'
import { zoneColorMap } from './zoneColors'
import { useRanch, useAction, type Device,type Flock,type Point, type Zone } from './workspace'
import PanelDialog from './PanelDialog.vue'
import IconGlyph from './IconGlyph.vue'

const { t, locale } = useI18n()
const { api, maintain, ranch } = useRanch()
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
const zones = ref<Zone[]>([])
const selected = ref<Zone>()
const editing = ref(false)
const removing = ref(false)
const name = ref('')
const points = ref<Point[]>([])
const history = ref<Point[][]>([])
const map = ref<InstanceType<typeof BoundaryMap>>()
const x = ref<number | ''>(''), y = ref<number | ''>('')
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
function choose(zone?: Zone, edit = false) {
  error.value = ''
  selected.value = zone
  editing.value = edit
  name.value = zone?.name ?? ''
  points.value = original()
  redo.value=[];history.value = []
  x.value = y.value = ''
  void nextTick(() => map.value?.fit())
}
function change(next: Point[], continuing = false) {
  if (busy.value) return
  if(!continuing){history.value.push(points.value);redo.value=[]}
  points.value = next
}
function append() {
  if (x.value === '' || y.value === '' || points.value.length >= 999) return
  change([...points.value, [x.value, y.value]])
  x.value = y.value = ''
  void nextTick(() => map.value?.fit())
}
function save() {
  if (!name.value.trim() || issue.value) return
  void run(async () => {
    const current = selected.value
    const body = {
      name: name.value.trim(), version: current?.version,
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
  choose(zones.value[0])
}))
</script>

<template>
  <div class="zone-layout">
    <section class="card zone-list">
      <div class="split"><h2>{{ t('zones') }} · {{ zones.length }}</h2>
        <button v-if="maintain&&!editing" class="btn primary" :disabled="editing || busy" @click="choose(undefined,true)"><IconGlyph name="plus" />{{ t('addZone') }}</button>
      </div>
      <p v-if="!zones.length" class="empty">{{ t(busy ? 'loading' : 'noZones') }}</p>
      <input v-if="zones.length>8" class="field" type="search" v-model="filter" :placeholder="t('zoneName')">
      <button v-for="z in zones.filter(v=>v.name.toLowerCase().includes(filter.toLowerCase()))" :key="z.id" class="zone-choice" :disabled="busy || editing" :aria-pressed="z.id === selected?.id"
        @click="choose(z)">
        <span class="cluster"><span class="zone-dot" :style="{ background: zoneColors[z.id] }"></span><b>{{ z.name }}</b></span>
        <small>{{ z.boundary_geojson ? number(area(z.boundary_geojson.coordinates[0]) / 10000) + ' ha' : t('noBoundary') }}<template v-if="deviceCounts[z.id]"> · {{ t('zoneDeviceBadge', { n: deviceCounts[z.id] }) }}</template></small>
      </button>
    </section>
    <section class="card map-card">
      <div class="split mb-4">
        <input v-if="editing" v-model="name" class="field" maxlength="100" :aria-label="t('zoneName')" :placeholder="t('zoneName')">
        <h2 v-else class="cluster"><span v-if="selected" class="zone-dot" :style="{ background: zoneColors[selected.id] }"></span><span>{{ selected?.name ?? t('zones') }}</span></h2>
        <div v-if="maintain && !editing && selected" class="cluster">
          <button class="text-btn danger" :disabled="busy" @click="error=''; removing=true">{{ t('remove') }}</button>
          <button class="btn" :disabled="busy" @click="choose(selected,true)">{{ t('editZone') }}</button>
        </div>
        <div v-if="editing" class="cluster">
          <button class="btn" :disabled="busy" @click="cancel">{{ t('cancel') }}</button>
          <button class="btn primary" :disabled="busy || !name.trim() || !!issue" @click="save">{{ t('save') }}</button>
        </div>
      </div>
      <p v-if="error && !removing" role="alert" class="alert">{{ t(error) }}</p>
      <BoundaryMap ref="map" :selected-zone="selected" :zone-colors="zoneColors" :device-counts="deviceCounts" :points="points" :others="others" :home="home" :initial-zoom="ranch.longitude != null && ranch.latitude != null ? 15 : 4" :editing="editing && !busy" @change="change" @choose="choose" />
      <div class="split row-line">
        <div class="cluster">
          <b>{{ issue ? '—' : number(sqm / 10000) }} {{t('areaHa')}}</b>
          <span>{{ issue ? '—' : number(sqm / 10000 * (locale==='zh-CN'?15:2.471054)) }} {{ t('areaOther') }}</span>
          <span>{{ issue ? '—' : number(sqm) }} m²</span>
        </div>
        <small>{{ t('vertices', { n: points.length }) }}</small>
      </div>
      <div v-if="selected&&!editing" class="cluster"><router-link :to="{path:'/ranch/devices',query:{zone_id:selected.id}}">{{t('nav_devices')}} · {{devices.filter(d=>d.zone_id===selected?.id).length}} ↗</router-link>
      <router-link :to="{path:'/ranch/livestock',query:{zone_id:selected.id}}">{{t('flocks')}} · {{flocks.filter(d=>d.zone_id===selected?.id).length}} ↗</router-link></div>
      <template v-if="editing">
        <div class="split">
          <small>{{ t('drawTip') }}</small>
          <div class="cluster">
            <button class="text-btn" :disabled="!history.length || busy" @click="undoChange()">{{ t('undo') }}</button>
            <button class="text-btn" :disabled="!redo.length||busy" @click="undoChange(true)">{{t('redo')}}</button>
            <button class="text-btn danger" :disabled="!points.length || busy" @click="change([])">{{ t('clearBoundary') }}</button>
          </div>
        </div>
        <p v-if="issue" class="alert" role="alert">{{ t(issue) }}</p>
        <form class="cluster coordinate mt-3" @submit.prevent="append">
          <input v-model.number="x" :placeholder="t('longitude')" :aria-label="t('longitude')" class="field" type="number" min="-180" max="180" step="any" required>
          <input v-model.number="y" :placeholder="t('latitude')" :aria-label="t('latitude')" class="field" type="number" min="-90" max="90" step="any" required>
          <button class="btn" :disabled="points.length >= 999 || busy">{{ t('addPoint') }}</button>
        </form>
      </template>
    </section>
  </div>
  <PanelDialog v-if="removing" :title="t('deleteZone')" :error="error" :busy="busy" danger action="remove"
    @submit="remove" @cancel="removing = false; error = ''">
    {{ t('confirmRemove', { name: selected?.name }) }}
  </PanelDialog>
</template>
