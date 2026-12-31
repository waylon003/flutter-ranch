<script setup lang="ts">
import { token } from '../styles/theme'
import { useThemeMode } from '../styles/themeMode'
import { computed, ref } from 'vue'
import { NButton, useThemeVars } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { rangeLabel, series, type Measurement } from './wool'
import WorkspaceChart from './WorkspaceChart.vue'

const { detail } = defineProps<{detail:Measurement}>()
const { t } = useI18n()
const themeVars = useThemeVars()
const { isDark, accentPreset } = useThemeMode()
const focus=ref(true)
const binCount = ref(31)
const histogram = computed(() => {
  void isDark.value
  void accentPreset.value
  const tv = themeVars.value
  const count = binCount.value
  const {bins, step} = series(detail, count)
  const indices=bins.flatMap((v,i)=>v?[i]:[])
  const active=focus.value&&indices.length>0
  const barColor = tv.primaryColorSuppl
  return {
    backgroundColor: 'transparent',
    dataZoom: count===256?[{
      type: 'slider',
      bottom: 10,
      height: 22,
      showDataShadow: false,
      startValue: active ? Math.max(0, indices[0] - 5) : 0,
      endValue: active ? Math.min(255, indices.at(-1)! + 5) : 255,
      fillerColor: token('brand-accent-soft', 'rgba(249, 115, 22, 0.18)'),
      borderColor: tv.borderColor,
      backgroundColor: tv.tableHeaderColor,
      textStyle: { color: tv.textColor3 },
      handleStyle: { color: barColor, borderColor: barColor },
    }]:[],
    animation: false, grid: { left: 55, top: 20, bottom: count===256?70:46, right: 26 },
    tooltip: {
      trigger: 'axis',
      renderMode: 'richText',
      backgroundColor: tv.popoverColor,
      borderColor: tv.borderColor,
      borderWidth: 1,
      textStyle: { color: tv.textColor1, fontSize: 12 },
      axisPointer: { type: 'shadow', label: {
        formatter: ({value}:{value:string}) => rangeLabel(Number(value),step,count),
      }},
    },
    xAxis: {
      type: 'category',
      data: bins.map((_,i) => String(i)),
      name: 'μm',
      nameGap: 6,
      nameTextStyle: { color: tv.textColor3 },
      axisLine: { lineStyle: { color: tv.dividerColor } },
      axisLabel: { color: tv.textColor3, hideOverlap: true, formatter: (v:string) => count === 31 && v === '30' ? '≥30' : String(Number(v) * step) },
    },
    yAxis: {
      type: 'value',
      minInterval: 1,
      splitNumber: 4,
      axisLabel: { color: tv.textColor3 },
      splitLine: { lineStyle: { type: 'dashed', color: token('chart-grid', tv.dividerColor) } },
    },
    series: [{ type: 'bar', name: t('points'), data: bins, barWidth: count===31 ? '78%' : '94%', itemStyle: { color: barColor, borderRadius: [3, 3, 0, 0] } }],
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
