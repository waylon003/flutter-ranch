<script setup lang="ts">
import { token } from '../styles/theme'
import { computed, ref } from 'vue'
import { NButton } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { rangeLabel, series, type Measurement } from './wool'
import WorkspaceChart from './WorkspaceChart.vue'

const { detail } = defineProps<{detail:Measurement}>()
const { t } = useI18n()
const focus=ref(true)
const binCount = ref(31)
const histogram = computed(() => {
  const count = binCount.value
  const {bins, step} = series(detail, count)
  const indices=bins.flatMap((v,i)=>v?[i]:[])
  const active=focus.value&&indices.length>0
  return {
    dataZoom: count===256?[{type:'slider',bottom:10,height:22,showDataShadow:false,startValue:active?Math.max(0,indices[0]-5):0,endValue:active?Math.min(255,indices.at(-1)!+5):255,fillerColor:token('boundary-fill'),borderColor:token('line'),handleStyle:{color:token('chart-bar')}}]:[],
    animation: false, grid: { left: 55, top: 20, bottom: count===256?70:46, right: 26 },
    tooltip: { trigger: 'axis', renderMode: 'richText', axisPointer: { type: 'shadow', label: {
      formatter: ({value}:{value:string}) => rangeLabel(Number(value),step,count),
    }} },
    xAxis: { type: 'category', data: bins.map((_,i) => String(i)), name: 'μm', nameGap: 6,
      axisLabel: { hideOverlap: true, formatter: (v:string) => count === 31 && v === '30' ? '≥30' : String(Number(v) * step) } },
    yAxis: { type: 'value', minInterval: 1, splitNumber:4,splitLine:{lineStyle:{type:'dashed',color:token('chart-grid')}} },
    series: [{ type: 'bar', name: t('points'), data: bins, barWidth: count===31 ? '78%' : '94%', itemStyle: {color:token('chart-bar'),borderRadius:[3,3,0,0]} }],
  }
})
</script>

<template>
  <div class="split">
    <h2>{{ t('histogram') }}</h2>
    <div class="cluster">
      <small>{{ t('widthUm', { n: series(detail, binCount).step }) }}</small>
      <button v-if="binCount===256" class="text-btn" type="button" @click="focus=!focus">{{t(focus?'allBins':'focusBins')}}</button>
      <NButton v-for="n in [31,256]" :data-testid="'wool-bins-' + n" :key="n" size="small" :type="binCount === n ? 'primary' : 'default'" :aria-pressed="binCount === n" @click="binCount=n;focus=true">{{ t('bins',{n}) }}</NButton>
    </div>
  </div>
  <WorkspaceChart :label="t('bins',{n: binCount})" :option="histogram" />
</template>
