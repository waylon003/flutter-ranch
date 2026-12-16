<script setup lang="ts">
defineOptions({name:"WoolStatistics"})
import {useI18n} from 'vue-i18n'
import type {Measurement} from './wool'
defineProps<{detail:Measurement}>()
const {t}=useI18n()
const metrics=['mean','cv','stddev','median','minimum','maximum','points'] as const
</script>
<template><div class="stats">
<div v-for="m in metrics" :key="m"><small>{{t(m)}}</small>
 <b>{{m==='points'?detail.record.stats[m]:detail.record.stats[m].toFixed(2)}} <small v-if="m!=='points'">{{m==='cv'?'%':'μm'}}</small></b>
</div></div></template>
<style scoped>
.stats{grid-template-columns:repeat(10,minmax(0,1fr));padding:0;background:none}
.stats div{grid-column:span 2;padding:12px;background:var(--bg-subtle);border-radius:10px}
.stats div:nth-child(-n+2){grid-column:span 5;border-top:2px solid var(--brand-accent)}
.stats div:nth-child(-n+2) b{font-size:32px;line-height:1.25}
.stats small{font-size:13px;color:var(--text-secondary);font-weight:500}
@media(max-width:650px){.stats div{grid-column:span 5}.stats div:nth-child(-n+2) b{font-size:24px}.stats div:last-child{grid-column:span 10}}
</style>
