<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import { NButton, NInput, NInputNumber } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import IconGlyph from './IconGlyph.vue'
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
  canvas?: boolean
  drawer?: boolean
  pin?: Point
  locator?: boolean
  movable?: boolean
  selectedZone?: Zone
  zoneColors?: Record<string, string>
  deviceCounts?: Record<string, number>
}>()
const emit = defineEmits<{ pin:[point:Point]; choose:[zone:Zone]; change: [points: Point[], continuing?: boolean] }>()
const { t } = useI18n()
const fullscreen = ref(false)
const layerOpen = ref(false)
const screenAction = computed(() => fullscreen.value ? 'exitFullscreen' : 'fullscreen')
const dock = ref<HTMLElement>()
function escape(e: KeyboardEvent) {
  if (e.key !== 'Escape') return
  if (layerOpen.value) layerOpen.value = false
  else if (vertex.value !== -1) vertex.value = -1
  else fullscreen.value = false
}
const view = ref<HTMLDivElement>()
const tile = ref<HTMLDivElement>()
const width = ref(1), height = ref(1)
const center = ref<Point>(props.home)
const zoom = ref(15)
const scale = computed(() => 256 * 2 ** zoom.value)
const origin = computed(() => project(center.value))
const grid = ref(!configured)
type MapFailure = 'auth' | 'load' | 'script-timeout' | 'tiles-timeout'
const failure = ref<MapFailure>()
const loading = ref(configured)
const invalid = computed(() => props.points.length >= 3 && !!boundaryIssue(props.points))
const layer=ref('satellite'),address=ref(''),locationError=ref(false),vertex=ref(-1),coords=ref<[number|'', number|'']>(['',''])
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
function toggleCoordinate(){
  vertex.value = vertex.value === -2 ? -1 : -2
  coords.value = ['', '']
}
function adjust(){
  const [x,y] = coords.value
  if(x === '' || y === '' || Math.abs(x)>180 || Math.abs(y)>90) return
  if (vertex.value === -2) {
    add([x,y])
    void nextTick(fit)
  } else {
    const next=[...props.points]
    next[vertex.value]=[x,y]
    emit('change',next)
  }
  vertex.value=-1
}
function setLayer(value:string){
 layerOpen.value=false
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
const dragging = ref(-1)
let start: Point = [0,0]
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
  if (props.movable) { emit('pin',point); return }
  if (!props.editing || props.points.length >= 999) return
  emit('change', [...props.points, point])
}
function dragStart(e: PointerEvent, i: number) {
  if ((!props.editing && !props.movable) || e.button !== 0 || !e.isPrimary) return
  vertex.value=-1
  start = [e.clientX,e.clientY]
  moved = false
  dragging.value = i
  ;(e.currentTarget as SVGCircleElement).setPointerCapture(e.pointerId)
}
function move(e: PointerEvent) {
  if (dragging.value < 0 || !e.isPrimary) return
  if (!moved && Math.hypot(e.clientX-start[0], e.clientY-start[1]) < 4) return
  if (props.movable) emit('pin',geo(e))
  else if (props.editing) {
    const next = [...props.points]
    next[dragging.value] = geo(e)
    emit('change', next, moved)
  }
  moved = true
}
function endDrag(e: PointerEvent) {
  if (!e.isPrimary) return
  if (!moved && props.editing && dragging.value >= 0) {
    vertex.value=dragging.value
    coords.value=[...props.points[vertex.value]]
  }
  dragging.value=-1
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
  const points = props.points.length ? [...props.points] : props.others.flatMap(z => z.boundary_geojson?.coordinates[0] ?? [])
  if (!points.length) { navigate(props.home, props.initialZoom); return }
  if (props.pin) points.push(props.pin)
  const xy = points.map(project)
  const xs = xy.map(p => p[0]), ys = xy.map(p => p[1])
  const left = Math.min(...xs), right = Math.max(...xs), top = Math.min(...ys), bottom = Math.max(...ys)
  // 为抽屉、搜索和编辑栏预留空间，让定位后的顶点仍可点选。
  const west = props.drawer && width.value >= 680 ? 292 : 0
  const east = 64
  const north = props.locator ? 0 : 70
  const south = (dock.value?.offsetHeight ?? 0) + 32
  const w = Math.max(100, width.value-west-east)
  const h = Math.max(80, height.value-north-south)
  const level = points.length===1 ? 16 : Math.min(18, Math.log2(Math.min(w/(right-left), h/(bottom-top)) * 0.84 / 256))
  const pixels = 256 * 2 ** Math.max(3, level)
  navigate(unproject([(left+right)/2 + (east-west)/(2*pixels), (top+bottom)/2 + (south-north)/(2*pixels)]),level)
}
watch(()=>props.points,()=>{if(!props.editing && !props.locator)fit()},{flush:'post'})
watch(()=>props.drawer,fit,{flush:'post'})
defineExpose({ fit, navigate })
function fail(reason: MapFailure) {
  if (disposed || failure.value) return
  window.clearTimeout(timeout)
  loading.value = false
  failure.value = reason
  grid.value = true
}
const unsubscribe = observeFailure(() => fail('auth'))
onMounted(async () => {
  window.addEventListener('keydown', escape)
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
  timeout = window.setTimeout(() => fail(map ? 'tiles-timeout' : 'script-timeout'), 18000)
  try {
    const { Map } = await loadMaps()
    if (disposed || failure.value) return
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
  } catch { fail('load') }
})
watch(grid, () => navigate(center.value, zoom.value))
onUnmounted(() => {
  window.removeEventListener('keydown', escape)
  disposed = true
  window.clearTimeout(timeout)
  observer.disconnect()
  unsubscribe()
  mapsEvents.forEach(listener => listener.remove())
})
</script>

<template>
  <div class="geo-view" :class="{fullscreen,canvas,locator,'has-drawer':drawer}">
      <div v-if="!locator" class="map-search float-panel">
        <NInput
          v-model:value="address"
          clearable
          :bordered="false"
          class="map-search-input"
          :placeholder="t('mapSearch')"
          :input-props="{ type: 'search', 'aria-label': t('mapSearch') }"
          @keydown.enter.prevent="locate"
          @update:value="locationError = false"
        />
        <button type="button" class="icon-btn" :aria-label="t('locate')" :title="t('locate')" :disabled="!address.trim()" @click="locate"><IconGlyph name="search"/></button>
        <button type="button" class="icon-btn" :aria-label="t('homeMap')" :title="t('homeMap')" @click="navigate(home,initialZoom)"><IconGlyph name="home"/></button>
        <span v-if="locationError" class="alert">{{t('notFound')}}</span>
      </div>
      <slot name="drawer"/>
      <div ref="view" class="map-view" :class="{ gridmap: grid }" :data-source="grid ? 'grid' : layer"
        :aria-busy="!grid && loading" :data-map-error="failure">
      <div v-show="!grid" ref="tile" class="tiles"></div>
      <div v-if="grid" class="gridpad" @click="add(geo($event))"></div>
      <svg class="map-paths" width="100%" height="100%" aria-hidden="true">
        <polygon v-for="zone in others" :key="zone.id" :points="path(zone.boundary_geojson?.coordinates[0] ?? [])"
          :stroke="colorFor(zone.id)" stroke-width="2" stroke-dasharray="6 3" :fill="hexAlpha(colorFor(zone.id), 0.14)" :class="{pick:!editing&&!locator}" @click.stop="!editing&&emit('choose',zone)" />
        <polygon class="boundary" :points="path(points)" :stroke="invalid?'var(--danger)':currentColor" stroke-width="2.5" :fill="invalid?'rgba(214,76,62,0.22)':hexAlpha(currentColor, 0.24)"/>
        <g v-for="o in zones" :key="'badge-'+o.z.id" :transform="`translate(${o.at[0]}, ${o.at[1]})`" :class="{pick:!editing&&!locator}" @click.stop="!editing&&emit('choose',o.z)">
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
          <g v-for="(edge,i) in edges" :key="i" :transform="`translate(${edge.x}, ${edge.y})`">
            <circle r="5" class="midpoint"/>
            <circle r="20" fill="transparent" class="hit insert" @click.stop="insert(i)"/>
          </g>
        </g>
        <g v-for="(pt,i) in points" :key="i" :transform="`translate(${screen(pt)})`">
          <circle r="7" class="vertex" :class="{active:vertex===i || dragging===i}"/>
          <circle v-if="editing" r="20" fill="transparent" class="hit handle"
            @pointerdown.stop="dragStart($event,i)" @pointermove="move" @pointerup="endDrag" @pointercancel="dragging=-1"
            @click.stop @contextmenu.prevent="remove(i)"/>
        </g>
        <g v-if="pin" :transform="`translate(${screen(pin)})`" class="centre-pin">
          <path fill="var(--brand-accent)" stroke="white" stroke-width="2" d="M0 0Q-14 -14 -14 -22a14 14 0 1 1 28 0Q14 -14 0 0Z"/>
          <circle cy="-22" r="5" fill="white"/>
          <circle v-if="movable" class="hit" cy="-17" r="24" fill="transparent" @pointerdown.stop="dragStart($event,0)" @pointermove="move" @pointerup="endDrag" @pointercancel="dragging=-1"/>
        </g>
      </svg>
      <div class="map-controls">
        <button v-if="!locator" class="icon-btn" type="button" :aria-label="t(screenAction)" :title="t(screenAction)" @click="fullscreen=!fullscreen"><IconGlyph :name="screenAction"/></button>
        <button v-if="!locator" class="icon-btn" type="button" :title="t('layers')" :aria-label="t('layers')" :aria-expanded="layerOpen" @click="layerOpen=!layerOpen"><IconGlyph name="layers"/></button>
        <div v-if="layerOpen" class="layer-panel">
          <NButton
            v-for="item in ['satellite', 'hybrid', 'gridMap']"
            :key="item"
            quaternary
            size="small"
            class="layer-choice-btn"
            :aria-pressed="(grid ? 'gridMap' : layer) === item"
            :disabled="item !== 'gridMap' && (!configured || !!failure)"
            @click="setLayer(item)"
          >
            {{ t(item) }}
          </NButton>
        </div>
        <button class="icon-btn" type="button" :aria-label="t('fit')" :title="t('fit')" @click="fit"><IconGlyph name="fit"/></button>
        <button class="icon-btn" type="button" :aria-label="t('zoomIn')" @click="navigate(center, zoom+1)">＋</button>
        <button class="icon-btn" type="button" :aria-label="t('zoomOut')" @click="navigate(center, zoom-1)">−</button>
      </div>
    </div>
    <div v-if="$slots.default" ref="dock" class="dock-stack">
      <form v-if="editing && vertex !== -1" class="float-panel vertex-edit" @submit.prevent="adjust">
        <NInputNumber
          v-for="(key, i) in ['longitude', 'latitude']"
          :key="key"
          :value="coords[i] === '' ? null : Number(coords[i])"
          size="small"
          :show-button="false"
          :min="i ? -90 : -180"
          :max="i ? 90 : 180"
          :placeholder="t(key)"
          :input-props="{ 'aria-label': t(key), required: true }"
          @update:value="v => { coords[i] = v ?? '' }"
        />
        <NButton attr-type="submit" type="primary" size="small">{{ t(vertex === -2 ? 'addPoint' : 'fineTune') }}</NButton>
        <NButton v-if="vertex >= 0" type="error" ghost size="small" @click="remove(vertex)">{{ t('deletePoint') }}</NButton>
        <button type="button" class="icon-btn" :aria-label="t('close')" @click="vertex = -1">×</button>
      </form>
      <slot :toggle-coordinate="toggleCoordinate" :adding="vertex===-2"/>
    </div>
    <div class="map-footer">
      <span>{{ t(failure ? 'mapFailed' : grid ? 'gridMap' : loading ? 'loading' : layer) }}</span>
      <span v-if="!locator">WGS84 {{ center[0].toFixed(6) }}, {{ center[1].toFixed(6) }}</span>
    </div>
  </div>
</template>
<style scoped>
.map-paths text{fill:white;stroke:var(--glass);stroke-width:4px;paint-order:stroke;text-anchor:middle;font-size:12px;font-weight:600;stroke-linejoin:round}
.map-paths text.badge-count{fill:#141519;stroke:none;font-size:10.5px;font-weight:700;font-variant-numeric:tabular-nums}
.pick{pointer-events:all;cursor:pointer}
.geo-view {position:relative;min-width:0;isolation:isolate;container-type:inline-size}
.canvas,.canvas .map-view,.fullscreen .map-view{height:100%;border-radius:0}
.geo-view.fullscreen{position:fixed;inset:0;z-index:20;height:100dvh}
.locator .map-view{height:300px}
.hit{pointer-events:all;touch-action:none;cursor:grab}
.hit:active{cursor:grabbing}
.insert{cursor:copy}
.vertex.active{fill:var(--boundary);stroke:white;stroke-width:4px}
.midpoint{fill:var(--brand-accent-soft);stroke:var(--ink);stroke-width:1.5px}
.map-search{position:absolute;top:12px;left:50%;transform:translateX(-50%);width:min(366px,calc(100% - 140px));display:flex;align-items:center;z-index:1;padding:3px}
.has-drawer .map-search{left:max(304px,50% - 183px);transform:none;width:min(366px,calc(100% - 382px))}
.map-search .map-search-input{flex:1;min-width:0}
.map-search .alert{position:absolute;top:100%}
.map-controls,.layer-panel{position:absolute;display:grid;background:var(--glass);color:white;backdrop-filter:blur(10px);border-radius:13px;padding:3px;top:12px;right:12px}
.layer-panel{right:calc(100% + 6px);top:0}
.map-controls :is(.icon-btn,.layer-choice-btn){color:inherit;border:none;background:transparent}
.map-controls :is(.icon-btn,.layer-choice-btn):hover:not(:disabled),.layer-panel .layer-choice-btn[aria-pressed=true]{color:var(--boundary);background:var(--ops-current)}
.geo-view .icon-btn{width:44px;height:44px;flex:none}
.geo-view .btn,.geo-view .field{min-height:44px}
.map-footer{position:absolute;bottom:3px;right:6px;color:white;background:var(--glass);padding:1px 7px;border-radius:5px;font:11px/1.45 monospace;display:flex;gap:10px;pointer-events:none;max-width:95%}
.dock-stack{position:absolute;bottom:26px;left:10px;right:10px;display:flex;flex-direction:column;align-items:center;gap:8px;pointer-events:none}
/* 为卫星图与混合图底部的地图来源及操作链接留出空间。 */
.map-view:not(.gridmap) ~ .map-footer{bottom:22px}
.map-view:not(.gridmap) ~ .dock-stack{bottom:46px}
.dock-stack > *,.dock-stack :deep(.float-panel){pointer-events:auto}
.vertex-edit{padding:8px;display:flex;align-items:center;gap:6px;max-width:100%}
.vertex-edit input{width:142px}
@container (width < 680px){
 .map-search,.has-drawer .map-search{left:10px;transform:none;width:calc(100% - 82px)}
 .vertex-edit{display:grid;grid-template-columns:1fr 1fr auto}
 .vertex-edit input{width:100%}
 .vertex-edit button:last-child{grid-column:3;grid-row:1}
 .vertex-edit .btn{padding-inline:6px}
}
</style>
<style>
.float-panel{background:rgba(255,254,251,.96);backdrop-filter:blur(16px);border:1px solid #fff9;border-radius:14px;box-shadow:0 3px 18px #15120f2b;color:var(--ink)}
body:has(.geo-view.fullscreen){overflow:hidden}
</style>
