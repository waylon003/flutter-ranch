<script setup lang="ts">
import { onMounted, onUnmounted, ref, watch } from 'vue'
import { init, use, type ECharts, type EChartsCoreOption } from 'echarts/core'
import { BarChart, LineChart } from 'echarts/charts'
import { GridComponent,DataZoomSliderComponent, TooltipComponent, LegendComponent } from 'echarts/components'
import { SVGRenderer } from 'echarts/renderers'

use([BarChart, LineChart, GridComponent,DataZoomSliderComponent, TooltipComponent, LegendComponent, SVGRenderer])
const props = defineProps<{ option: EChartsCoreOption; label: string }>()
const root = ref<HTMLElement>()
let chart: ECharts | undefined
let observer: ResizeObserver
onMounted(() => {
  chart = init(root.value!, undefined, { renderer: 'svg' })
  chart.setOption(props.option)
  observer = new ResizeObserver(() => chart?.resize())
  observer.observe(root.value!)
})
watch(() => props.option, value => chart?.setOption(value, true))
onUnmounted(() => {
  observer.disconnect()
  chart?.dispose()
})
</script>
<template>
  <div ref="root" role="img" :aria-label="label" class="workspace-chart"></div>
</template>
