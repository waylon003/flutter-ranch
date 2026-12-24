<script setup lang="ts">
import { computed } from 'vue'
import { NTag, NTooltip } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import type { ModulePerms, Role } from '../../ranch/workspace'

export type PermBadgeTone = 'accent' | 'info' | 'warning' | 'success' | 'neutral'

interface BadgeChip {
  key: string
  label: string
  tone: PermBadgeTone
  tooltip?: string
}

const props = withDefaults(defineProps<{
  perms?: ModulePerms
  role?: Role
  custom?: boolean
  label?: string
  tone?: PermBadgeTone
  tooltip?: string
  size?: 'tiny' | 'small'
}>(), {
  perms: undefined,
  role: undefined,
  custom: false,
  label: undefined,
  tone: 'info',
  tooltip: undefined,
  size: 'small',
})

const { t } = useI18n()

const TONE_MAP: Record<PermBadgeTone, { color: string; textColor: string; borderColor: string }> = {
  accent: { color: '#FFF3E8', textColor: '#A7450C', borderColor: '#F6D3B3' },
  info: { color: '#EBF4FA', textColor: '#1D5F8A', borderColor: '#CBE0EE' },
  warning: { color: '#FEF3C7', textColor: '#B45309', borderColor: '#F5D98A' },
  success: { color: '#EAF7F0', textColor: '#1E7A50', borderColor: '#C5E6D4' },
  neutral: { color: '#F0EFEA', textColor: '#57534E', borderColor: '#E3E1DC' },
}

const summaryLines = computed(() => {
  if (!props.perms) return []
  const p = props.perms
  return [
    `${t('module_iot')}: ${t('permission_' + p.iot.level)}`,
    `${t('module_asset')}: ${t('permission_' + p.asset.level)}`,
    `${t('module_task')}: ${t('permission_' + p.task.level)}${p.task.level !== 'none' ? ' · ' + t('scope_' + p.task.scope) : ''}`,
    `${t('module_finance')}: ${t('permission_' + p.finance.level)}${p.finance.level !== 'none' && p.finance.sensitive ? ' · ' + t('sensitiveFinanceBadge') : ''}`,
  ]
})

const chips = computed<BadgeChip[]>(() => {
  if (props.label) {
    return [{ key: 'single', label: props.label, tone: props.tone, tooltip: props.tooltip }]
  }
  if (!props.perms) return []
  const list: BadgeChip[] = []
  const p = props.perms
  if (p.finance.level !== 'none') {
    list.push({
      key: 'finance',
      label: t('financeBadge_' + p.finance.level),
      tone: p.finance.level === 'admin' ? 'accent' : 'info',
    })
  }
  if (p.finance.level !== 'none' && p.finance.sensitive) {
    list.push({
      key: 'sensitive',
      label: t('sensitiveFinanceBadge'),
      tone: 'warning',
    })
  }
  if (p.task.level !== 'none' && p.task.scope === 'assigned_only') {
    list.push({
      key: 'task-scope',
      label: t('assignedTasksBadge'),
      tone: 'neutral',
    })
  }
  if (props.custom) {
    list.push({
      key: 'custom',
      label: t('customPermissions'),
      tone: 'neutral',
    })
  }
  return list
})
</script>

<template>
  <span v-if="chips.length" class="m-perm-badges">
    <NTooltip
      v-for="chip in chips"
      :key="chip.key"
      trigger="hover"
      placement="top"
      :disabled="!chip.tooltip && !summaryLines.length"
    >
      <template #trigger>
        <NTag
          class="m-perm-badge"
          :size="size"
          round
          :color="TONE_MAP[chip.tone]"
        >
          {{ chip.label }}
        </NTag>
      </template>
      <div class="m-perm-tooltip">
        <template v-if="chip.tooltip">
          <div>{{ chip.tooltip }}</div>
        </template>
        <template v-else>
          <div v-if="role" class="m-perm-tooltip__title">{{ t('role_' + role) }} · {{ t('permissionMatrix') }}</div>
          <div v-for="line in summaryLines" :key="line" class="m-perm-tooltip__line">{{ line }}</div>
        </template>
      </div>
    </NTooltip>
  </span>
</template>

<style scoped>
.m-perm-badges {
  display: inline-flex;
  flex-wrap: wrap;
  gap: 5px;
  align-items: center;
}
.m-perm-badge {
  font-weight: 500;
  cursor: default;
}
.m-perm-tooltip {
  display: grid;
  gap: 4px;
  font-size: 12px;
  line-height: 1.5;
  max-width: 280px;
}
.m-perm-tooltip__title {
  font-weight: 600;
  color: #FFFFFF;
  margin-bottom: 2px;
}
.m-perm-tooltip__line {
  color: #E7E5E4;
}
</style>
