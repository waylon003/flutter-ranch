<script setup lang="ts">
import { useI18n } from 'vue-i18n'
defineProps<{ page: number; next: string | null; busy: boolean }>()
defineEmits<{ back: []; forward: [] }>()
const { t } = useI18n()
</script>
<template>
  <div v-if="page > 1 || next" class="pager cluster">
    <button class="btn" :disabled="page === 1 || busy" @click="$emit('back')">{{ t('previous') }}</button>
    <span>{{ t('pageNumber', { n: page }) }}</span>
    <button class="btn" :disabled="!next || busy" @click="$emit('forward')">{{ t('next') }}</button>
  </div>
</template>
