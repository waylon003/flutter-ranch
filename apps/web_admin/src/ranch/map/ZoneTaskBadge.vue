<script setup lang="ts">
import { useI18n } from 'vue-i18n'
import type { ZoneOverlayData } from './types'

defineProps<{ zone: ZoneOverlayData }>()
const { t } = useI18n()
</script>

<template>
  <button
    type="button"
    class="zone-task-badge"
    :class="{ 'is-overdue': zone.overdueTaskCount > 0 }"
    :aria-label="zone.name + ' · ' + t('mapTaskSummary', { open: zone.openTaskCount, overdue: zone.overdueTaskCount })"
    @mousedown.stop
  >
    <span>{{ t(zone.openTaskCount === 1 ? 'mapOneTask' : 'mapTaskCount', { n: zone.openTaskCount }) }}</span>
  </button>
</template>

<style scoped>
.zone-task-badge {
  pointer-events: auto;
  cursor: pointer;
  border: 0;
  padding: 0 3px;
  background: transparent;
  white-space: nowrap;
  font-variant-numeric: tabular-nums;
}
.zone-task-badge span {
  display: block;
  border-radius: 12px;
  padding: 0 8px;
  font-size: 12px;
  line-height: 22px;
  font-weight: 650;
  color: #134e4a;
  background: #ccfbf1;
  box-shadow: 0 1px 4px #0004;
}
.zone-task-badge.is-overdue span {
  color: #78350f;
  background: #fcd34d;
}
.zone-task-badge:hover span, .zone-task-badge:focus-visible span {
  outline: 2px solid white;
}
</style>
