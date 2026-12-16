<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { distance,project, unproject, boundaryIssue } from './geometry'
import { geocode,configured, loadMaps, observeFailure } from './maps'
import type { Point, Zone } from './workspace'

const props = defineProps<{ home: Point; initialZoom: number; points: Point[]; others: Zone[]; editing: boolean }>()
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
const zones=computed(()=>props.others.flatMap(z=>{
 const ring=z.boundary_geojson?.coordinates[0].slice(0,-1)
 if(!ring?.length)return []
 return [{z,at:screen(ring.reduce<Point>((p,v)=>[p[0]+v[0]/ring.length,p[1]+v[1]/ring.length],[0,0]))}]
}))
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
          stroke="var(--other-boundary)" stroke-width="2" stroke-dasharray="6 3" fill="transparent" :class="{pick:!editing}" @click.stop="!editing&&emit('choose',zone)" />
        <text v-for="o in zones" :key="o.z.id" :x="o.at[0]" :y="o.at[1]" :class="{pick:!editing}" @click.stop="!editing&&emit('choose',o.z)">{{o.z.name}}</text>
        <polygon class="boundary" :points="path(points)" :stroke="invalid?'var(--danger)':'var(--boundary)'" stroke-width="2.5" fill="var(--boundary-fill)"/>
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
.pick{pointer-events:all;cursor:pointer}
.map-controls{max-width:calc(100% - 24px);background:var(--glass);color:white;backdrop-filter:blur(10px);border-radius:16px;padding:4px}
.map-controls .btn{background:transparent;box-shadow:none;color:white}
.map-controls .btn:hover,.map-controls .btn[aria-pressed=true]{color:var(--boundary);background:var(--ops-current)}
.vertex-edit{padding:8px;background:var(--bg-subtle)}
.vertex-edit input{max-width:132px}
</style>
