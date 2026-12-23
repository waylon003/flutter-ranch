<script setup lang="ts">
import { useI18n } from 'vue-i18n'
import IconGlyph from './ranch/IconGlyph.vue'
defineProps<{ busy?: boolean; refreshTestId?: string }>()
defineEmits<{ refresh: [] }>()
const { t } = useI18n()
</script>

<template>
  <Teleport to="#page-actions">
    <slot/>
    <button class="icon-btn" type="button" :title="t('refresh')" :aria-label="t('refresh')" :data-testid="refreshTestId" :disabled="busy" @click="$emit('refresh')">
      <IconGlyph name="refresh"/>
    </button>
  </Teleport>
</template>
