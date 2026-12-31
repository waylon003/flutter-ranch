<script setup lang="ts">
import PageActions from './PageActions.vue'
import {area} from './ranch/geometry'
import type {Zone} from './ranch/workspace'
import {token} from './styles/theme'
import {NSkeleton, useThemeVars} from 'naive-ui'
import {useThemeMode} from './styles/themeMode'
import {useRouter} from 'vue-router'
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRanch, useAction } from './ranch/workspace'
import WorkspaceChart from './ranch/WorkspaceChart.vue'
import IconGlyph from './ranch/IconGlyph.vue'

interface Dashboard {
  inactive_device_count:number;attention_flock_count:number;zone_count: number; sheep_count: number; flock_count: number
  low_stock_inventory_count: number
  expiring_inventory_count: number
  withholding_flock_count: number
  broken_asset_count: number
  pending_task_count: number | null
  overdue_task_count: number | null
  pending_finance_tx_count: number | null
  active_devices: Record<'wool_analyzer' | 'ai_camera' | 'rfid_printer', number>
  temporary_count_30d:number;animal_count_30d:number;wool_records_30d: number; mean_um_30d: number | null
  wool_trend: { date: string; record_count: number; mean_um: number | null }[]
  recent_camera_sessions: { device_id:string; id: string; device_name: string; started_at_ms: number; total: number | null }[]
}
const { t, locale } = useI18n()
const themeVars = useThemeVars()
const { isDark, accentPreset } = useThemeMode()
const { api, ranch, role, date } = useRanch()
const updatedAt=defineModel<number>()
const { busy, error, run } = useAction()
const router=useRouter()
const openSession=(s:Dashboard['recent_camera_sessions'][number])=>router.push({path:'/ranch/camera',query:{device_id:s.device_id,session_id:s.id}})
const total=computed(()=>Object.values(dash.value!.active_devices).reduce((a,b)=>a+b,0))
const types=['wool_analyzer','ai_camera','rfid_printer'] as const
const hectares=ref<number>()
const dash = ref<Dashboard>()
const metrics = computed(() => {
  const d = dash.value
  return d ? [
    ['zones', 'zones', d.zone_count], ['flocks', 'livestock', d.flock_count],
    ['sheep', 'livestock', d.sheep_count], ['devices', 'devices', Object.values(d.active_devices).reduce((sum, n) => sum + n, 0)],
  ] as const : []
})
const alerts = computed(() => {
  const d = dash.value
  if (!d) return []
  return [
    { id: 'low-stock', label: 'overviewLowStock', count: d.low_stock_inventory_count, to: '/ranch/inventory?category=ALL&stock=LOW_STOCK' },
    { id: 'expiring', label: 'overviewExpiring', count: d.expiring_inventory_count, to: '/ranch/inventory?category=ALL&stock=EXPIRING' },
    { id: 'withholding', label: 'overviewWithholding', count: d.withholding_flock_count, to: '/ranch/livestock?tab=flocks&status=active' },
    { id: 'pending-tasks', label: 'taskStatus_PENDING', count: d.pending_task_count, to: '/ranch/tasks?status=PENDING' },
    { id: 'overdue-tasks', label: 'taskStatus_OVERDUE', count: d.overdue_task_count, to: '/ranch/tasks?status=OVERDUE' },
    { id: 'broken-assets', label: 'overviewBrokenAssets', count: d.broken_asset_count, to: '/ranch/assets?status=BROKEN' },
    { id: 'pending-finance', label: 'overviewPendingFinance', count: d.pending_finance_tx_count, to: '/ranch/finance?tab=transactions&status=PENDING_REVIEW' },
  ].filter(item => item.count != null)
})
const option = computed(() => {
  void isDark.value
  void accentPreset.value
  const tv = themeVars.value
  const today = new Date()
  const dates = Array.from({length: 30}, (_,i) => new Date(today.valueOf() - (29-i)*86400000).toISOString().slice(0,10))
  const counts = new Map(dash.value?.wool_trend.map(day => [day.date, day]))
  for (const date of counts.keys()) if (!dates.includes(date)) dates.push(date)
  dates.sort()
  return {
    backgroundColor: 'transparent',
    animation: false,
    tooltip: {
      trigger: 'axis',
      renderMode: 'richText',
      backgroundColor: tv.popoverColor,
      borderColor: tv.borderColor,
      borderWidth: 1,
      textStyle: { color: tv.textColor1, fontSize: 12 },
      axisPointer: { label: { formatter: ({value}:{value:string}) => value + ' UTC' } },
    },
    legend: { bottom: 0, itemWidth: 14, itemHeight: 9, textStyle: { color: tv.textColor2 } },
    grid: { left: 38, right: 46, top: 40, bottom: 60 },
    xAxis: {
      type: 'category',
      data: dates.map(day => day.slice(5)),
      axisLine: { lineStyle: { color: tv.dividerColor } },
      axisLabel: { color: tv.textColor3, hideOverlap: true, showMaxLabel: true, interval: (i:number) => counts.has(dates[i]) || i % 7 === 0 },
      axisTick: { show: false },
    },
    yAxis: [
      { type: 'value', name: t('records'), nameTextStyle: { color: tv.textColor3 }, minInterval: 1, axisLabel: { color: tv.textColor3 }, splitLine: { lineStyle: { type: 'dashed', color: token('chart-grid', tv.dividerColor) } } },
      { type: 'value', name: 'μm', nameTextStyle: { color: tv.textColor3 }, scale: true, axisLabel: { color: tv.textColor3 }, splitLine: { show: false } },
    ],
    series: [
      { name: t('todayCount'), type: 'bar', data: dates.map(d => counts.get(d)?.record_count ?? 0),
        itemStyle: { color: token('chart-slate', tv.textColor3), borderRadius: [3, 3, 0, 0] }, barMaxWidth: 20 },
      { name: t('meanLabel'), type: 'line', yAxisIndex: 1, connectNulls: false, showAllSymbol: true, symbol: 'circle', symbolSize: 9,
        itemStyle: { color: tv.primaryColorSuppl, borderWidth: 2, borderColor: tv.cardColor },
        lineStyle: { color: tv.primaryColorSuppl, width: 2 },
        data: dates.map(d => counts.get(d)?.mean_um == null ? null : Number(counts.get(d)!.mean_um!.toFixed(2))) },
    ],
  }
})
let timer: number
function refreshDashboard() {
  if (document.hidden || busy.value) return
  void run(async () => { dash.value = await api<Dashboard>('/dashboard')
    updatedAt.value=Date.now()
    hectares.value=undefined
    if(dash.value.zone_count){
      const zones=await api<Zone[]>('/zones').catch(()=>null)
      hectares.value=zones?.reduce((sum,z)=>sum+area(z.boundary_geojson?.coordinates[0]??[])/10000,0)
    } })
}
onMounted(() => {
  refreshDashboard()
  timer = window.setInterval(refreshDashboard, 60000)
  document.addEventListener('visibilitychange', refreshDashboard)
})
onUnmounted(() => {
  window.clearInterval(timer)
  document.removeEventListener('visibilitychange', refreshDashboard)
})
</script>

<template>
  <PageActions :busy="busy" @refresh="refreshDashboard"/>
  <p v-if="error" class="alert" role="alert">{{ t(error) }}</p>
  <NSkeleton v-else-if="busy && !dash" height="80px" :repeat="4"/>
  <template v-else-if="dash">
    <div class="split overview-meta"><span v-if="ranch.locality">{{ ranch.locality }}, {{ ranch.state_code }} · {{ ranch.time_zone }}</span>
      <span v-else><router-link v-if="role==='owner'" to="/ranch/settings">{{t('setLocation')}}</router-link><template v-else>{{t('locationPending')}}</template> · {{t('provisionalZone')}} {{ranch.time_zone}}</span><span>{{ t('role_'+role) }}</span></div>
    <div v-if="!dash.zone_count&&!total&&!dash.inactive_device_count" class="card cluster mb-4"><b>{{t('quickStart')}}</b><router-link v-for="(key,i) in ['zones','devices','livestock']" :key="key" class="inline-link" :to="'/ranch/'+key"><span>{{i+1}} · {{t(['addZone','addDevice','addFlock'][i])}}</span><IconGlyph name="arrowRight" :size="14" /></router-link></div>
    <div class="metrics">
      <router-link v-for="[key,route,value] in metrics" :key="key" class="card metric" :to="{path:'/ranch/'+route,query:key==='sheep'?{tab:'sheep'}:{}}">
        <div class="split"><span>{{ t(key) }}</span><IconGlyph :name="key" /></div>
        <strong>{{ value.toLocaleString(locale) }}</strong>
        <small v-if="key==='zones'" class="inline-link"><span><template v-if="hectares!=null">{{ hectares.toLocaleString(locale,{maximumFractionDigits:2}) }} ha · </template>{{t('manageZones')}}</span><IconGlyph name="arrowRight" :size="13" /></small><span v-if="key==='flocks'&&dash.attention_flock_count" class="badge attention">{{t('health_attention')}} · {{dash.attention_flock_count}}</span>
      </router-link>
    </div>
    <section v-if="alerts.length" class="card overview-alerts" data-testid="dashboard-alerts">
      <h2>{{ t('overviewAlerts') }}</h2>
      <div class="alert-links">
        <router-link
          v-for="item in alerts"
          :key="item.id"
          :to="item.to"
          class="alert-chip"
          :class="{ 'has-count': Number(item.count) > 0 }"
          :data-testid="'dashboard-' + item.id + '-link'"
        >
          <span class="alert-chip__label">{{ t(item.label) }}</span>
          <span
            class="alert-chip__count"
            :class="{ 'is-active': Number(item.count) > 0 }"
          >{{ (item.count ?? 0).toLocaleString(locale) }}</span>
        </router-link>
      </div>
    </section>
    <div class="overview-grid">
      <section class="card">
        <div class="split"><h2>{{ t('woolTrend') }}</h2><small>{{t('utcTrend')}}</small></div>
        <div class="cluster summary">
          <div>{{ t('records') }}<strong>{{ dash.wool_records_30d }}</strong></div>
          <div>{{t('tagCount')}}<strong>{{dash.animal_count_30d}}</strong></div>
          <div>{{t('tempCount')}}<strong>{{dash.temporary_count_30d}}</strong></div>
          <div>{{ t('mean') }}<strong>{{ dash.mean_um_30d?.toFixed(2) ?? '—' }} <small>μm</small></strong></div>
        </div>
        <WorkspaceChart v-if="dash.wool_trend.length" :option="option" :label="t('woolTrend')" />
        <p v-else class="empty">{{ t('noWool') }}</p>
      </section>
      <section class="card">
        <div class="split"><h2>{{ t('deviceMix') }}</h2><router-link class="inline-link" to="/ranch/devices"><span>{{ t('seeAll') }}</span><IconGlyph name="arrowRight" :size="14" /></router-link></div>
        <div v-for="type in types" :key="type" class="row-line split"><span>{{ t(type) }}</span><b>{{ dash.active_devices[type]??0 }}</b><div class="meter"><i :style="{width:100*(dash.active_devices[type]??0)/Math.max(1,total)+'%'}"/></div></div>
        <div class="split"><span v-if="dash.inactive_device_count" class="badge attention">{{t('inactive')}} · {{dash.inactive_device_count}}</span><router-link v-if="role==='owner'||role==='admin'" class="inline-link" to="/ranch/devices?add=1"><IconGlyph name="plus" :size="14" /><span>{{t('addDevice')}}</span></router-link></div>
      </section>
    </div>
    <section class="card">
      <div class="split mb-4"><h2>{{ t('camera') }}</h2><router-link class="inline-link" to="/ranch/camera"><span>{{ t('seeAll') }}</span><IconGlyph name="arrowRight" :size="14" /></router-link></div>
      <div v-if="dash.recent_camera_sessions.length" class="table-wrap">
        <table>
          <thead><tr><th>{{ t('ai_camera') }}</th><th>{{ t('start') }}</th><th class="num">{{ t('total') }}</th></tr></thead>
          <tbody><tr tabindex="0" class="clickable" :data-testid="'overview-session-' + item.id" @click="openSession(item)" @keydown.enter="openSession(item)" v-for="item in dash.recent_camera_sessions" :key="item.id">
            <td>{{ item.device_name }}</td><td>{{ item.started_at_ms ? date(item.started_at_ms) : t('unknown') }}</td>
            <td class="num">{{ item.total ?? t('unknown') }}</td>
          </tr></tbody>
        </table>
      </div>
      <p v-else class="empty">{{ t('noCamera') }}</p>
    </section>
  </template>
</template>

<style scoped>
.overview-alerts { margin-bottom: 18px }
.alert-links {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  margin-top: 12px;
}
.alert-chip {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  min-height: 36px;
  padding: 5px 8px 5px 12px;
  border-radius: 999px;
  background: var(--bg-subtle);
  border: 1px solid var(--border-hairline);
  color: var(--text-secondary);
  font-size: 13.5px;
  font-weight: 500;
  text-decoration: none;
  transition: background-color 150ms var(--ease-ui), border-color 150ms var(--ease-ui), color 150ms var(--ease-ui);
}
.alert-chip:hover {
  background: var(--bg-hover);
  border-color: var(--border-strong);
  color: var(--ink);
  text-decoration: none;
}
.alert-chip.has-count {
  border-color: var(--warning-border);
  color: var(--ink);
}
.alert-chip.has-count:hover {
  background: var(--warning-bg);
  border-color: var(--warning);
  color: var(--ink);
}
.alert-chip__label {
  line-height: 1.25;
}
.alert-chip__count {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 22px;
  height: 22px;
  padding: 0 7px;
  border-radius: 999px;
  background: var(--neutral-bg);
  color: var(--text-muted);
  font-size: 12px;
  font-weight: 650;
  line-height: 1;
  font-variant-numeric: tabular-nums;
  flex-shrink: 0;
}
.alert-chip__count.is-active {
  background: var(--warning-bg);
  color: var(--warning);
  border: 1px solid var(--warning-border);
}
@media (max-width: 767px) {
  .alert-links { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 8px }
  .alert-chip { justify-content: space-between; min-height: 42px }
}
</style>
