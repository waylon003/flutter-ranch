<script setup lang="ts">
import { NButton, NSkeleton } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import IconGlyph from './ranch/IconGlyph.vue'
defineProps<{ busy?: boolean; filtered?: boolean; label?: string; icon?: string }>()
defineEmits<{ clear: [] }>()
const { t } = useI18n()
</script>
<template>
  <NSkeleton v-if="busy" height="38px" :repeat="3" />
  <div v-else class="empty">
    <IconGlyph :name="icon || 'document'" />
    <p>{{ t(filtered ? 'emptyFilter' : label || 'emptyList') }}</p>
    <NButton v-if="filtered" size="small" data-testid="empty-clear-filters-btn" @click="$emit('clear')">
      {{ t('clearFilters') }}
    </NButton>
    <slot v-else />
  </div>
</template>
