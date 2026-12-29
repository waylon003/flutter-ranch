<script setup lang="ts">
import { onBeforeUnmount, ref } from 'vue'
import { NButton, NModal, useMessage } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { errorKey } from './workspace'
import { photoTypes, validPhoto, type PhotoStore } from './ossPhoto'
import PhotoImage from './PhotoImage.vue'

const props = defineProps<{
  store: PhotoStore
  owner?: string
  photos?: string[]
  prefix: string
  label: string
  busy?: boolean
  readonly?: boolean
  removable?: boolean
}>()
defineEmits<{ remove: [index: number] }>()
const { t } = useI18n()
const toast = useMessage()
const input = ref<HTMLInputElement>()
const pending = ref<{ file: File; url: string; key?: string }[]>([])
const progress = ref('')
const preview = ref('')

function choose() {
  const files = Array.from(input.value?.files ?? [])
  input.value!.value = ''
  if (!files.every(validPhoto)) {
    toast.error(t('photoInvalid'))
    return
  }
  for (const file of files) pending.value.push({ file, url: URL.createObjectURL(file) })
}

function discard(index: number) {
  URL.revokeObjectURL(pending.value.splice(index, 1)[0].url)
}
onBeforeUnmount(() => pending.value.forEach(item => URL.revokeObjectURL(item.url)))

// 资产和任务在 complete 时即关联。财务要等流水保存后才能签名，重试时沿用已确认的键和本地预览。
async function upload(id: string, attached?: (key: string) => void) {
  const items = [...pending.value]
  const keys: string[] = []
  try {
    for (const [index, item] of items.entries()) {
      progress.value = t('photoProgress', { current: index + 1, total: items.length })
      item.key ??= await props.store.upload(id, item.file)
      keys.push(item.key)
      if (attached) {
        attached(item.key)
        discard(0)
      }
    }
    return keys
  } catch (error) {
    toast.error(t(errorKey(error)))
    throw error
  } finally {
    progress.value = ''
  }
}
defineExpose({ upload })
</script>

<template>
  <section class="photo-field" :aria-label="label">
    <div v-if="!readonly" class="photo-tools">
      <NButton size="small" :disabled="busy" :data-testid="prefix + '-choose'" @click="input?.click()">
        {{ t('photoChoose') }}
      </NButton>
      <input ref="input" hidden type="file" multiple :disabled="busy" :accept="photoTypes.join(',')"
        :data-testid="prefix + '-input'" :aria-label="label" @change="choose">
      <span class="muted" role="status">{{ progress || t('photoHint') }}</span>
    </div>
    <div v-if="photos?.length || pending.length" class="photo-grid">
      <div v-for="(key, index) in photos" :key="key + index">
        <button type="button" class="thumb" :aria-label="t('zoomPhoto') + ' ' + (index + 1)"
          :data-testid="prefix + '-view-' + index" @click="preview = key">
          <PhotoImage :store="store" :owner="owner || ''" :object-key="key" :alt="label">
            <template #default="{ failed }">{{ failed ? t('taskPhotoUnavailable') : '…' }}</template>
          </PhotoImage>
        </button>
        <NButton v-if="removable" text type="error" size="small" :disabled="busy"
          :data-testid="prefix + '-remove-' + index" @click="$emit('remove', index)">{{ t('remove') }}</NButton>
      </div>
      <div v-for="(item, index) in pending" :key="item.url">
        <img class="thumb" :src="item.url" :alt="item.file.name" :data-testid="prefix + '-pending-' + index">
        <NButton text size="small" :disabled="busy" :data-testid="prefix + '-discard-' + index"
          @click="discard(index)">{{ t('remove') }}</NButton>
      </div>
    </div>
    <NModal :show="!!preview" @update:show="preview = ''">
      <div class="photo-lightbox">
        <PhotoImage v-if="preview" :store="store" :owner="owner || ''" :object-key="preview" :alt="label">
          <template #default="{ failed }">{{ failed ? t('taskPhotoUnavailable') : '…' }}</template>
        </PhotoImage>
        <NButton :data-testid="prefix + '-close'" @click="preview = ''">{{ t('close') }}</NButton>
      </div>
    </NModal>
  </section>
</template>

<style scoped>
.photo-field { display: grid; gap: 10px; width: 100%; grid-column: 1 / -1; }
.photo-tools, .photo-grid { display: flex; gap: 10px; flex-wrap: wrap; align-items: center; font-size: 13px; }
.photo-grid > div, .photo-lightbox { display: grid; justify-items: center; gap: 6px; }
.thumb { display: block; width: 88px; height: 80px; padding: 0; border-radius: 8px; overflow: hidden;
  border: 1px solid var(--border-hairline); background: var(--nav); color: var(--ink); object-fit: cover; }
button.thumb { cursor: zoom-in; }
.thumb :deep(img) { display: block; width: 100%; height: 100%; object-fit: cover; }
.photo-lightbox { max-width: 92vw; width: fit-content; padding: 12px; background: var(--nav); border-radius: 12px; }
.photo-lightbox :deep(img) { max-height: 78vh; max-width: 86vw; object-fit: contain; }
</style>
