<script setup lang="ts">
import {NDatePicker} from 'naive-ui'
import {useI18n} from 'vue-i18n'
import {preset,type WallRange} from './time'
const props=defineProps<{zone:string;local?:boolean}>()
const range=defineModel<WallRange>({required:true})
const {t}=useI18n()
function quick(n:number){range.value=preset(n,props.zone)}
</script>
<template>
 <div class="time-range">
 <small>{{t(local?'local':'range')}} · {{zone}} · {{t('from')}} / {{t('until')}}</small>
 <NDatePicker v-model:formatted-value="range" type="datetimerange" value-format="yyyy-MM-dd HH:mm:ss" format="yyyy-MM-dd HH:mm" clearable :start-placeholder="t('from')" :end-placeholder="t('until')" :default-time="['00:00:00','00:00:00']"/>
 <div class="cluster"><button v-for="n in [1,7,30,0]" :key="n" type="button" class="chip" :aria-pressed="JSON.stringify(range)===JSON.stringify(preset(n,zone))" :data-testid="'range-days-' + n" @click="quick(n)">{{t(n===0?'anyTime':n===1?'day0':'day'+n)}}</button></div>
 </div>
</template>
<style scoped>.time-range{display:grid;gap:6px;width:min(100%,390px);min-width:0}.chip{background:var(--bg-subtle);color:var(--text-secondary);font-size:12px;border:1px solid var(--border-hairline);border-radius:999px;padding:4px 10px;transition:background-color 150ms var(--ease-ui),border-color 150ms var(--ease-ui),color 150ms var(--ease-ui)}.chip:hover{background:var(--bg-hover);border-color:var(--border-strong);color:var(--ink)}.chip[aria-pressed=true]{background:var(--brand-accent-soft);border-color:var(--brand-accent-border);color:var(--accent-text)}@media(max-width:540px){.time-range{width:100%}.chip{padding:5px 7px}}</style>
