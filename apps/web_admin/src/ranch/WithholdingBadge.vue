<script setup lang="ts">
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import { formatDisplayDate } from './date'

const props = withDefaults(defineProps<{
  until?: string | null
  compact?: boolean
  testId?: string
}>(), {
  until: null,
  compact: false,
  testId: undefined,
})

const { t, locale } = useI18n()

const formattedDate = computed(() => formatDisplayDate(props.until, locale.value))
const labelText = computed(() =>
  props.until ? t('whpUntil', { date: formattedDate.value }) : t('whpBadgeShort'),
)
</script>

<template>
  <span
    class="whp-badge"
    :class="{ 'is-compact': compact }"
    :data-testid="testId"
    :title="labelText"
  >
    <span class="whp-badge__mark" aria-hidden="true">{{ t('map3dWarning') }}</span>
    <span v-if="!compact" class="whp-badge__text">{{ labelText }}</span>
  </span>
</template>

<style scoped>
.whp-badge {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 2px 8px 2px 3px;
  border-radius: 999px;
  background: var(--danger-bg);
  color: var(--danger);
  border: 1px solid rgba(194, 53, 43, 0.28);
  font-size: 11.5px;
  font-weight: 650;
  line-height: 1.25;
  white-space: nowrap;
  font-variant-numeric: tabular-nums;
}
.whp-badge.is-compact {
  padding: 1px;
  border-color: rgba(194, 53, 43, 0.35);
}
.whp-badge__mark {
  display: inline-grid;
  place-items: center;
  width: 16px;
  height: 16px;
  border-radius: 999px;
  background: var(--danger);
  color: #ffffff;
  font-size: 10px;
  font-weight: 800;
  line-height: 1;
  flex: none;
}
.whp-badge__text {
  line-height: 1.2;
}
</style>
