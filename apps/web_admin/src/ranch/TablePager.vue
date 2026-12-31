<script setup lang="ts">
import { NButton } from 'naive-ui'
import { useI18n } from 'vue-i18n'
defineProps<{ page: number; next: string | null; busy: boolean }>()
defineEmits<{ back: []; forward: [] }>()
const { t } = useI18n()
</script>
<template>
  <div v-if="page > 1 || next" class="pager cluster">
    <NButton size="small" :disabled="page === 1 || busy" data-testid="pager-previous-btn" @click="$emit('back')">{{ t('previous') }}</NButton>
    <span>{{ t('pageNumber', { n: page }) }}</span>
    <NButton size="small" :disabled="!next || busy" data-testid="pager-next-btn" @click="$emit('forward')">{{ t('next') }}</NButton>
  </div>
</template>
