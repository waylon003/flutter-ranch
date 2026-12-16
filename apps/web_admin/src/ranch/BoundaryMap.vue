<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { distance,project, unproject, boundaryIssue } from './geometry'
import { geocode,configured, loadMaps, observeFailure } from './maps'
import { ZONE_PALETTE, hexAlpha, visualCenter, zoneColor } from './zoneColors'
import type { Point, Zone } from './workspace'

const props = defineProps<{
  home: Point
  initialZoom: number
  points: Point[]
  others: Zone[]
  editing: boolean
  selectedZone?: Zone
  zoneColors?: Record<string, string>
  deviceCounts?: Record<string, number>
}>()
const emit = defineEmits<{ choose:[zone:Zone]; change: [points: Point[], continuing?: boolean] }>()
const { t } = useI18n()
const view = ref<HTMLDivElement>()
const tile = ref<HTMLDivElement>()
const width = ref(1), height = ref(1)
const center = ref<Point>(props.home)
const zoom = ref(15)
const scale = computed(() => 256 * 2 ** zoom.value)
const origin = computed(() => project(center.value))
const grid = ref(!configured)
const failed = ref(false)
const loading = ref(configured)
const invalid = computed(() => props.points.length >= 3 && !!boundaryIssue(props.points))
const layer=ref('satellite'),address=ref(''),locationError=ref(false),vertex=ref(-1),coords=ref<Point>([0,0])
const allZoneIds = computed(() => [
  ...props.others.map(z => z.id),
  ...(props.selectedZone ? [props.selectedZone.id] : []),
])
function colorFor(zoneId?: string): string {
  if (!zoneId) return ZONE_PALETTE[props.others.length % ZONE_PALETTE.length]
  return props.zoneColors?.[zoneId] ?? zoneColor(zoneId, allZoneIds.value)
}
const currentColor = computed(() => colorFor(props.selectedZone?.id))
const zones=computed(()=>props.others.flatMap(z=>{
 const ring=z.boundary_geojson?.coordinates[0].slice(0,-1)
 if(!ring?.length)return []
 const count = props.deviceCounts?.[z.id] ?? 0
 return [{
   z,
   at: screen(visualCenter(ring)),
   color: colorFor(z.id),
   count,
   badgeText: count > 99 ? '99+' : String(count),
 }]
}))
const selectedBadge = computed(() => {
  if (props.editing || !props.selectedZone || props.points.length < 3) return null
  const count = props.deviceCounts?.[props.selectedZone.id] ?? 0
  return {
    z: props.selectedZone,
    at: screen(visualCenter(props.points)),
    color: currentColor.value,
    count,
    badgeText: count > 99 ? '99+' : String(count),
  }
})
const edges=computed(()=>props.points.slice(0,props.points.length===2?1:undefined).flatMap((p,i)=>{
 if(props.points.length<2)return []
 const b=props.points[(i+1)%props.points.length],a1=screen(p),b1=screen(b)
 return [{x:(a1[0]+b1[0])/2,y:(a1[1]+b1[1])/2,label:distance(p,b)}]
}))
function adjust(){
 if(coords.value.some(v=>typeof v!=='number')||Math.abs(coords.value[0])>180||Math.abs(coords.value[1])>90)return
 const next=[...props.points];next[vertex.value]=[...coords.value];emit('change',next);vertex.value=-1
}
function setLayer(value:string){
 grid.value=value==='gridMap';layer.value=value
 if(!grid.value)map?.setMapTypeId(value)
}
async function locate(){
 locationError.value=false
 const pair=address.value.split(/[,，]/).map(v=>v.trim()?Number(v):NaN)
 if(pair.length===2&&Math.abs(pair[0])<=180&&Math.abs(pair[1])<=90){navigate([pair[0],pair[1]],15);return}
 try{navigate(await geocode(address.value),15)}catch{locationError.value=true}
}
watch(()=>props.points,()=>{vertex.value=-1})
let map: google.maps.Map | undefined
let observer: ResizeObserver
let disposed = false
let timeout = 0
let dragging = -1
let moved = false
const mapsEvents: google.maps.MapsEventListener[] = []

function screen(p: Point): Point {
  const [x,y] = project(p)
  return [(x - origin.value[0]) * scale.value + width.value / 2,
    (y - origin.value[1]) * scale.value + height.value / 2]
}
function geo(event: MouseEvent): Point {
  const rect = view.value!.getBoundingClientRect()
  const point = unproject([origin.value[0] + (event.clientX - rect.left - width.value / 2) / scale.value,
    origin.value[1] + (event.clientY - rect.top - height.value / 2) / scale.value])
  return [Number(point[0].toFixed(8)), Number(point[1].toFixed(8))]
}
function path(points: Point[]) { return points.map(p => screen(p).join(',')).join(' ') }
function add(point: Point) {
  if (!props.editing || props.points.length >= 999) return
  emit('change', [...props.points, point])
}
function dragStart(e: PointerEvent, i: number) {
  if (!props.editing || e.button !== 0) return
  vertex.value=i;coords.value=[...props.points[i]];moved = false
  dragging = i
  ;(e.currentTarget as SVGCircleElement).setPointerCapture(e.pointerId)
}
function move(e: PointerEvent) {
  if (dragging < 0 || !props.editing) return
  const next = [...props.points]
  next[dragging] = geo(e)
  emit('change', next, moved)
  moved = true
}
function remove(i: number) {
  if (props.editing) emit('change', props.points.filter((_, index) => index !== i))
}
function insert(i: number) {
  if (!props.editing || props.points.length >= 999) return
  const points = [...props.points]
  const a = points[i], b = points[(i + 1) % points.length]
  points.splice(i + 1, 0, [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2])
  emit('change', points)
}
function navigate(position: Point, level: number) {
  center.value = position
  zoom.value = Math.max(3, Math.min(21, level))
  map?.setCenter({ lat: position[1], lng: position[0] })
  map?.setZoom(zoom.value)
}
let pendingFit=false
function fit() {
  if(width.value<=1||height.value<=1){pendingFit=true;return}
  pendingFit=false
  const points = props.points.length ? props.points : props.others.flatMap(z => z.boundary_geojson?.coordinates[0] ?? [])
  if (!points.length) { navigate(props.home, props.initialZoom); return }
  const xy = points.map(project)
  const xs = xy.map(p => p[0]), ys = xy.map(p => p[1])
  const left = Math.min(...xs), right = Math.max(...xs), top = Math.min(...ys), bottom = Math.max(...ys)
  const level = right===left||bottom===top ? Math.min(17,props.initialZoom) : (Math.log2(Math.min(width.value / (right - left), height.value / (bottom - top)) * 0.7 / 256))
  navigate(unproject([(left + right) / 2, (top + bottom) / 2]), Math.min(18, level))
}
watch(()=>props.points,()=>{if(!props.editing)fit()},{flush:'post'})
defineExpose({ fit })
function fail() {
  loading.value = false
  failed.value = true
  grid.value = true
}
const unsubscribe = observeFailure(fail)
onMounted(async () => {
  const updateSize = () => {
    const previousWidth=width.value
    width.value = view.value!.clientWidth
    height.value = view.value!.clientHeight
    if (width.value<=1 || height.value<=1) pendingFit=true
    else if(pendingFit || !props.editing || (width.value!==previousWidth && props.points.length>=2))fit()
  }
  observer = new ResizeObserver(updateSize)
  observer.observe(view.value!)
  updateSize()
  fit()
  if (!configured) return
  timeout = window.setTimeout(fail, 18000)
  try {
    const { Map } = await loadMaps()
    if (disposed || failed.value) return
    map = new Map(tile.value!, {
      center: { lng: center.value[0], lat: center.value[1] }, zoom: zoom.value, mapTypeId: layer.value==='hybrid'?'hybrid':'satellite',
      tilt: 0, heading: 0, disableDefaultUI: true, gestureHandling: 'greedy', disableDoubleClickZoom: true,
      isFractionalZoomEnabled: true, clickableIcons: false,
    })
    mapsEvents.push(map.addListener('bounds_changed', () => {
      const c = map?.getCenter()
      if (c && !grid.value) {
        center.value = [c.lng(), c.lat()]
        zoom.value = map?.getZoom() ?? zoom.value
      }
    }), map.addListener('tilesloaded', () => {
      window.clearTimeout(timeout)
      loading.value = false
    }), map.addListener('click', (event: google.maps.MapMouseEvent) => {
      if (event.latLng) add([event.latLng.lng(), event.latLng.lat()])
    }))
  } catch { fail() }
})
watch(grid, () => navigate(center.value, zoom.value))
onUnmounted(() => {
  disposed = true
  window.clearTimeout(timeout)
  observer.disconnect()
  unsubscribe()
  mapsEvents.forEach(listener => listener.remove())
})
</script>

<template>
  <div class="geo-view">
    <div class="cluster mb-3">
        <input v-model="address" class="field" :aria-label="t('mapSearch')" :placeholder="t('mapSearch')" @keydown.enter.prevent="locate">
        <button type="button" class="btn" :disabled="!address.trim()" @click="locate">{{t('locate')}}</button>
        <button type="button" class="text-btn" @click="navigate(home,initialZoom)">{{t('homeMap')}}</button>
        <small v-if="locationError" class="error">{{t('notFound')}}</small>
      </div>
      <div ref="view" class="map-view" :class="{ gridmap: grid }" :data-source="grid ? 'grid' : layer">
      <div v-show="!grid" ref="tile" class="tiles"></div>
      <div v-if="grid" class="gridpad" @click="add(geo($event))"></div>
      <svg class="map-paths" width="100%" height="100%" aria-hidden="true">
        <polygon v-for="zone in others" :key="zone.id" :points="path(zone.boundary_geojson?.coordinates[0] ?? [])"
          :stroke="colorFor(zone.id)" stroke-width="2" stroke-dasharray="6 3" :fill="hexAlpha(colorFor(zone.id), 0.14)" :class="{pick:!editing}" @click.stop="!editing&&emit('choose',zone)" />
        <polygon class="boundary" :points="path(points)" :stroke="invalid?'var(--danger)':currentColor" stroke-width="2.5" :fill="invalid?'rgba(214,76,62,0.22)':hexAlpha(currentColor, 0.24)"/>
        <g v-for="o in zones" :key="'badge-'+o.z.id" :transform="`translate(${o.at[0]}, ${o.at[1]})`" :class="{pick:!editing}" @click.stop="!editing&&emit('choose',o.z)">
          <title>{{ o.z.name }}{{ o.count > 0 ? ' · ' + t('zoneDeviceBadge', { n: o.count }) : '' }}</title>
          <template v-if="o.count > 0">
            <rect x="-17" y="-17" width="34" height="34" rx="10" fill="rgba(23,25,31,0.92)" :stroke="o.color" stroke-width="2" />
            <g fill="none" stroke="#F4F5F7" stroke-width="1.6" stroke-linecap="round">
              <circle cx="0" cy="0" r="2.2" fill="#F4F5F7" stroke="none" />
              <path d="M-5.5 -4.2 A 6.8 6.8 0 0 0 -5.5 4.2 M5.5 -4.2 A 6.8 6.8 0 0 1 5.5 4.2" />
              <path d="M-9 -6.8 A 11 11 0 0 0 -9 6.8 M9 -6.8 A 11 11 0 0 1 9 6.8" opacity="0.72" />
            </g>
            <rect :x="o.badgeText.length > 2 ? 4 : 7" y="-23" :width="o.badgeText.length > 2 ? 26 : o.badgeText.length > 1 ? 22 : 18" height="17" rx="8.5" :fill="o.color" stroke="#141519" stroke-width="1.5" />
            <text class="badge-count" :x="o.badgeText.length > 2 ? 17 : o.badgeText.length > 1 ? 18 : 16" y="-11">{{ o.badgeText }}</text>
            <text y="30">{{ o.z.name }}</text>
          </template>
          <text v-else y="4">{{ o.z.name }}</text>
        </g>
        <g v-if="selectedBadge" :transform="`translate(${selectedBadge.at[0]}, ${selectedBadge.at[1]})`">
          <title>{{ selectedBadge.z.name }}{{ selectedBadge.count > 0 ? ' · ' + t('zoneDeviceBadge', { n: selectedBadge.count }) : '' }}</title>
          <template v-if="selectedBadge.count > 0">
            <rect x="-18" y="-18" width="36" height="36" rx="11" fill="rgba(23,25,31,0.96)" :stroke="selectedBadge.color" stroke-width="2.5" />
            <g fill="none" stroke="#F4F5F7" stroke-width="1.7" stroke-linecap="round">
              <circle cx="0" cy="0" r="2.3" fill="#F4F5F7" stroke="none" />
              <path d="M-5.5 -4.2 A 6.8 6.8 0 0 0 -5.5 4.2 M5.5 -4.2 A 6.8 6.8 0 0 1 5.5 4.2" />
              <path d="M-9 -6.8 A 11 11 0 0 0 -9 6.8 M9 -6.8 A 11 11 0 0 1 9 6.8" opacity="0.78" />
            </g>
            <rect :x="selectedBadge.badgeText.length > 2 ? 4 : 7" y="-24" :width="selectedBadge.badgeText.length > 2 ? 26 : selectedBadge.badgeText.length > 1 ? 22 : 18" height="17" rx="8.5" :fill="selectedBadge.color" stroke="#141519" stroke-width="1.5" />
            <text class="badge-count" :x="selectedBadge.badgeText.length > 2 ? 17 : selectedBadge.badgeText.length > 1 ? 18 : 16" y="-12">{{ selectedBadge.badgeText }}</text>
            <text y="32">{{ selectedBadge.z.name }}</text>
          </template>
          <text v-else y="4">{{ selectedBadge.z.name }}</text>
        </g>
        <text v-for="(edge,i) in edges" :key="i" :x="edge.x" :y="edge.y-12">{{edge.label}}</text>
        <g v-if="editing && points.length >= 3 && points.length < 999">
          <circle v-for="(pt,i) in points" :key="i" class="midpoint" r="4" :cx="(screen(pt)[0]+screen(points[(i+1)%points.length])[0])/2"
            :cy="(screen(pt)[1]+screen(points[(i+1)%points.length])[1])/2" @click.stop="insert(i)" />
        </g>
        <circle v-for="(pt,i) in points" :key="i" class="vertex" :class="{ draggable: editing }" :cx="screen(pt)[0]" :cy="screen(pt)[1]" r="6"
          @pointerdown.stop="dragStart($event,i)" @pointermove="move" @pointerup="dragging=-1" @pointercancel="dragging=-1"
          @click.stop @contextmenu.prevent="remove(i)" />
      </svg>
      <div class="map-controls">
        <button class="btn" type="button" :aria-label="t('zoomIn')" @click="navigate(center, zoom+1)">＋</button>
        <button class="btn" type="button" :aria-label="t('zoomOut')" @click="navigate(center, zoom-1)">−</button>
        <button class="btn" type="button" @click="fit">{{ t('fit') }}</button>
        <template v-if="configured&&!failed"><button v-for="item in ['satellite','hybrid','gridMap']" :key="item" class="btn" type="button" :aria-pressed="layer===item" @click="setLayer(item)">{{t(item)}}</button></template>
      </div>
    </div>
    <div v-if="editing&&vertex>=0" class="cluster vertex-edit">
      <input v-for="(key,i) in ['longitude','latitude']" :key="key" v-model.number="coords[i]" class="field" type="number" step="any" :aria-label="t(key)">
      <button type="button" class="btn" @click="adjust">{{t('fineTune')}}</button>
      <button type="button" class="btn danger" @click="remove(vertex)">{{t('deletePoint')}}</button>
    </div>
    <div class="map-footer split">
      <span>{{ t(failed ? 'mapFailed' : grid ? 'gridMap' : loading ? 'loading' : layer) }}</span>
      <span>WGS84　{{ center[0].toFixed(6) }}, {{ center[1].toFixed(6) }}</span>
    </div>
  </div>
</template>
<style scoped>
.map-paths text{fill:white;stroke:var(--glass);stroke-width:4px;paint-order:stroke;text-anchor:middle;font-size:12px;font-weight:600;stroke-linejoin:round}
.map-paths text.badge-count{fill:#141519;stroke:none;font-size:10.5px;font-weight:700;font-variant-numeric:tabular-nums}
.pick{pointer-events:all;cursor:pointer}
.map-controls{max-width:calc(100% - 24px);background:var(--glass);color:white;backdrop-filter:blur(10px);border-radius:16px;padding:4px}
.map-controls .btn{background:transparent;box-shadow:none;color:white}
.map-controls .btn:hover,.map-controls .btn[aria-pressed=true]{color:var(--boundary);background:var(--ops-current)}
.vertex-edit{padding:8px;background:var(--bg-subtle)}
.vertex-edit input{max-width:132px}
</style>
