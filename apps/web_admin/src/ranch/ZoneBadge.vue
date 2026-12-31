<script setup lang="ts">
import { useI18n } from 'vue-i18n'
import { RouterLink } from 'vue-router'
import IconGlyph from './IconGlyph.vue'

const { t } = useI18n()

defineProps<{
  zoneId: string | null | undefined
  label: string
  color?: string
  tab?: 'activity'
}>()
</script>

<template>
  <RouterLink
    v-if="zoneId"
    class="zone-badge"
    :to="{ path: '/ranch/zones', query: { zone_id: zoneId, tab } }"
    @click.stop
    @keydown.stop
    :title="t('openZoneMap') + ' · ' + label"
    :data-testid="`zone-badge-${zoneId}`"
  >
    <IconGlyph name="fence" :size="15" :style="{ color: color ?? '#F39A50' }" />
    <span>{{ label }}</span>
  </RouterLink>
  <span v-else class="zone-badge is-unassigned">
    <IconGlyph name="fence" :size="15" />
    <span>{{ t('unassigned') }}</span>
  </span>
</template>

<style scoped>
.zone-badge {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-height: 32px;
  max-width: 100%;
  padding: 3px 10px 3px 8px;
  border-radius: 999px;
  background: var(--bg-subtle);
  border: 1px solid var(--border-hairline);
  color: var(--ink);
  font-size: 13px;
  text-decoration: none;
  vertical-align: middle;
  transition: background-color 150ms var(--ease-ui), border-color 150ms var(--ease-ui), color 150ms var(--ease-ui);
}
.zone-badge[href]:hover {
  background: var(--brand-accent-soft);
  border-color: var(--brand-accent-border);
  color: var(--accent-text);
  text-decoration: none;
}
.zone-badge > span {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.zone-badge.is-unassigned {
  color: var(--text-muted);
}
@media (pointer: coarse), (max-width: 1180px) {
  .zone-badge { min-height: 44px; }
}
</style>
