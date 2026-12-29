<script setup lang="ts">
import { ref, watch } from 'vue'
import type { PhotoStore } from './ossPhoto'

const props = defineProps<{ store: PhotoStore; owner: string; objectKey: string; alt: string }>()
const src = ref('')
const failed = ref(false)

watch(() => [props.owner, props.objectKey], async ([owner, key], _, onCleanup) => {
  let current = true
  onCleanup(() => { current = false })
  src.value = ''
  failed.value = false
  if (!key) return
  try {
    const url = await props.store.resolve(owner, key)
    if (current) {
      src.value = url
      failed.value = !url
    }
  } catch {
    if (current) failed.value = true
  }
}, { immediate: true })
</script>

<template>
  <img v-if="src && !failed" :src="src" :alt="alt" loading="lazy" referrerpolicy="no-referrer" @error="failed = true">
  <slot v-else :failed="failed" />
</template>
