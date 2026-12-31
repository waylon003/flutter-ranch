<script setup lang="ts">
import { computed } from 'vue'
import { NTag } from 'naive-ui'
import { useI18n } from 'vue-i18n'

export type StatusSemantic = 'success' | 'warning' | 'danger' | 'info' | 'neutral'
export type StatusDomain = 'general' | 'asset' | 'task' | 'health' | 'member'

const props = withDefaults(defineProps<{
  status: string
  domain?: StatusDomain
  label?: string
  size?: 'tiny' | 'small' | 'medium'
  dot?: boolean
}>(), {
  domain: 'general',
  label: undefined,
  size: 'small',
  dot: false,
})

const { t, te } = useI18n()

const SEMANTIC_MAP: Record<string, StatusSemantic> = {
  ACTIVE: 'success',
  active: 'success',
  CONFIRMED: 'success',
  DONE: 'success',
  joined: 'success',
  healthy: 'success',
  resolved: 'success',
  success: 'success',
  MAINTENANCE: 'warning',
  PENDING_REVIEW: 'warning',
  invited: 'warning',
  attention: 'warning',
  received: 'warning',
  warning: 'warning',
  BROKEN: 'danger',
  VOID: 'danger',
  expired: 'danger',
  quarantine: 'danger',
  revoked: 'danger',
  disabled: 'danger',
  unbound: 'danger',
  danger: 'danger',
  IN_PROGRESS: 'info',
  in_progress: 'info',
  DRAFT: 'info',
  OFFLINE_QUEUED: 'info',
  factory: 'info',
  triaging: 'info',
  selected: 'info',
  info: 'info',
  TODO: 'neutral',
  DISPOSED: 'neutral',
  CANCELLED: 'neutral',
  ARCHIVED: 'neutral',
  inactive: 'neutral',
  unknown: 'neutral',
  none: 'neutral',
  neutral: 'neutral',
}

const TYPE_MAP: Record<StatusSemantic, 'success' | 'warning' | 'error' | 'info' | 'default'> = {
  success: 'success',
  warning: 'warning',
  danger: 'error',
  info: 'info',
  neutral: 'default',
}

const semantic = computed<StatusSemantic>(() => {
  const key = props.status
  return SEMANTIC_MAP[key] ?? SEMANTIC_MAP[key.toUpperCase()] ?? 'neutral'
})

const tagType = computed(() => TYPE_MAP[semantic.value])
const isOffline = computed(() => props.status.toUpperCase() === 'OFFLINE_QUEUED')

const displayLabel = computed(() => {
  if (props.label) return props.label
  const raw = props.status
  const candidates: string[] = []
  if (props.domain === 'asset') candidates.push(`assetStatus_${raw.toUpperCase()}`)
  if (props.domain === 'task') candidates.push(`taskStatus_${raw.toUpperCase()}`)
  if (props.domain === 'health') candidates.push(`health_${raw.toLowerCase()}`)
  candidates.push(
    `status_${raw.toUpperCase()}`,
    `assetStatus_${raw.toUpperCase()}`,
    `taskStatus_${raw.toUpperCase()}`,
    `health_${raw.toLowerCase()}`,
    raw,
    raw.toLowerCase(),
  )
  for (const key of candidates) {
    if (te(key)) return t(key)
  }
  return t('unknownStatus')
})
</script>

<template>
  <NTag
    class="m-status-tag"
    :size="size"
    :type="tagType"
    :bordered="false"
    round
  >
    <span class="m-status-tag__inner">
      <svg
        v-if="isOffline"
        class="m-status-tag__icon"
        viewBox="0 0 16 16"
        width="12"
        height="12"
        fill="none"
        stroke="currentColor"
        stroke-width="1.6"
        stroke-linecap="round"
        stroke-linejoin="round"
        aria-hidden="true"
      >
        <path d="M4.5 11.5h7a2.5 2.5 0 0 0 .4-4.96A3.8 3.8 0 0 0 4.6 5.4a2.7 2.7 0 0 0-.1 6.1Z" />
        <path d="M2 2l12 12" />
      </svg>
      <span v-else-if="dot" class="m-status-tag__dot" />
      <span>{{ displayLabel }}</span>
    </span>
  </NTag>
</template>

<style scoped>
.m-status-tag {
  font-weight: 550;
  letter-spacing: 0.01em;
  line-height: 1.25;
}
.m-status-tag__inner {
  display: inline-flex;
  align-items: center;
  gap: 5px;
}
.m-status-tag__dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background-color: currentColor;
  flex: none;
}
.m-status-tag__icon {
  flex: none;
}
</style>
