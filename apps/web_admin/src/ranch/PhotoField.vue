<script setup lang="ts">
import { computed, onBeforeUnmount, ref } from 'vue'
import { NButton, NModal, useMessage } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { errorKey } from './workspace'
import { photoTypes, validPhoto, type PhotoStore } from './ossPhoto'
import IconGlyph from './IconGlyph.vue'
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
const emit = defineEmits<{ remove: [index: number] }>()
const { t } = useI18n()
const toast = useMessage()
const input = ref<HTMLInputElement>()
const pending = ref<{ file: File; url: string; key?: string }[]>([])
const progress = ref('')
const locked = computed(() => props.busy || !!progress.value)
const dragDepth = ref(0)
const dragging = computed(() => !props.readonly && !locked.value && dragDepth.value > 0)
const preview = ref<{ src: string; local: boolean }>()
// 任务详情原有的按照片 ID 定位方式也要保留。
const taskDetail = computed(() => props.prefix === 'task-complete-photo')
const cards = computed(() => [
  ...(props.photos ?? []).map((src, index) => ({ src, index, local: false, alt: props.label })),
  ...pending.value.map(({ url, file }, index) => ({ src: url, index, local: true, alt: file.name })),
])

function addFiles(files: File[]) {
  if (props.readonly || locked.value || !files.length) return
  if (!files.every(validPhoto)) {
    toast.error(t('photoInvalid'))
    return
  }
  for (const file of files) pending.value.push({ file, url: URL.createObjectURL(file) })
}

function choose() {
  addFiles(Array.from(input.value?.files ?? []))
  input.value!.value = ''
}

function drag(event: DragEvent) {
  const transfer = event.dataTransfer
  if (!transfer?.types.includes('Files')) return
  if (props.readonly || locked.value) {
    transfer.dropEffect = 'none'
    return
  }
  // 子元素之间移动时，先进入新元素再离开旧元素。
  if (event.type === 'dragenter') dragDepth.value++
  else if (!dragDepth.value) dragDepth.value = 1
  transfer.dropEffect = 'copy'
}

function drop(event: DragEvent) {
  dragDepth.value = 0
  const count = pending.value.length
  addFiles(Array.from(event.dataTransfer?.files ?? []))
  // 与文件选择器一样，通知抽屉存在未保存的修改。
  if (pending.value.length > count) input.value?.dispatchEvent(new Event('input', { bubbles: true }))
}

function remove(local: boolean, index: number) {
  if (props.readonly || locked.value) return
  if (local) discard(index)
  else if (props.removable) emit('remove', index)
  input.value?.dispatchEvent(new Event('input', { bubbles: true }))
}

function discard(index: number) {
  const [item] = pending.value.splice(index, 1)
  if (preview.value?.src === item.url) preview.value = undefined
  URL.revokeObjectURL(item.url)
}
onBeforeUnmount(() => pending.value.forEach(item => URL.revokeObjectURL(item.url)))

// 资产和任务在 complete 时即关联。财务要等流水保存后才能签名，重试时沿用已确认的键和本地预览。
async function upload(id: string, attached?: (key: string) => void) {
  dragDepth.value = 0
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
  <section
    class="photo-field"
    :class="{ 'is-dragging': dragging }"
    :aria-label="label"
    :data-testid="prefix + '-field'"
    @dragenter.prevent="drag"
    @dragover.prevent="drag"
    @dragleave="dragDepth = Math.max(0, dragDepth - 1)"
    @drop.prevent.stop="drop"
  >
    <input v-if="!readonly" ref="input" hidden type="file" multiple :disabled="locked" :accept="photoTypes.join(',')"
      :data-testid="prefix + '-input'" :aria-label="label" @change="choose">

    <div class="photo-grid">
      <div v-for="(card, position) in cards" :key="card.local ? card.src : card.index + card.src" class="photo-card"
        :class="{ 'has-remove': !readonly && (card.local || removable) }"
        :data-testid="taskDetail && !card.local ? 'task-photo-' + (store.photoId(owner || '', card.src) || card.index) : undefined">
        <button type="button" class="photo-view" :aria-label="t('zoomPhoto') + ' ' + (position + 1)"
          :data-testid="prefix + (card.local ? '-pending-view-' : '-view-') + card.index"
          @click="preview = card" @dragstart.prevent>
          <img v-if="card.local" :src="card.src" :alt="card.alt" :data-testid="prefix + '-pending-' + card.index">
          <PhotoImage v-else :store="store" :owner="owner || ''" :object-key="card.src" :alt="label">
            <template #default="{ failed }">
              <span v-if="failed" :data-testid="taskDetail ? 'task-photo-unavailable-' + card.index : undefined">
                {{ t('taskPhotoUnavailable') }}
              </span>
              <span v-else>{{ t('loading') }}</span>
            </template>
          </PhotoImage>
          <span v-if="card.local" class="photo-badge">{{ t('photoPending') }}</span>
          <span class="photo-mask"><span class="photo-icon"><IconGlyph name="search" /></span></span>
        </button>
        <button v-if="!readonly && (card.local || removable)" type="button" class="photo-remove photo-icon"
          :disabled="locked" :aria-label="t('remove') + ' ' + (position + 1)"
          :data-testid="prefix + (card.local ? '-discard-' : '-remove-') + card.index"
          @click="remove(card.local, card.index)">
          <IconGlyph name="clearBoundary" />
        </button>
      </div>

      <button v-if="!readonly" type="button" class="photo-choose" :class="{ 'is-empty': !cards.length }"
        :disabled="locked" :data-testid="prefix + '-choose'" @click="input?.click()">
        <template v-if="!cards.length">
          <IconGlyph name="publish" :size="26" />
          <strong>{{ t('photoDrop') }}</strong>
          <span class="photo-hint">{{ t('photoHint') }}</span>
        </template>
        <template v-else>
          <IconGlyph name="plus" :size="24" />
          {{ t('photoChoose') }}
        </template>
      </button>
    </div>

    <div v-if="dragging" role="status" class="drop-prompt" :data-testid="prefix + '-drop-prompt'">
      <IconGlyph name="publish" :size="24" />{{ t('photoRelease') }}
    </div>
    <div v-if="progress" class="photo-progress" role="status" :data-testid="prefix + '-progress'">
      <IconGlyph name="upload" :size="16" />{{ progress }}
    </div>

    <NModal :show="!!preview" @update:show="preview = undefined">
      <div class="photo-lightbox" :data-testid="taskDetail ? 'task-photo-preview' : undefined">
        <img v-if="preview?.local" :src="preview.src" :alt="label">
        <PhotoImage v-else-if="preview" :store="store" :owner="owner || ''" :object-key="preview.src" :alt="label">
          <template #default="{ failed }">{{ failed ? t('taskPhotoUnavailable') : t('loading') }}</template>
        </PhotoImage>
        <NButton :data-testid="prefix + '-close'" @click="preview = undefined">
          <span :data-testid="taskDetail ? 'task-photo-close-btn' : undefined">{{ t('close') }}</span>
        </NButton>
      </div>
    </NModal>
  </section>
</template>

<style scoped>
.photo-field {
  container-type: inline-size;
  position: relative;
  grid-column: 1 / -1;
  width: 100%;
  min-width: 0;
  line-height: 1.45;
}
.photo-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 10px;
}
@container (min-width: 500px) {
  .photo-grid { grid-template-columns: repeat(4, minmax(0, 1fr)); }
}
@container (max-width: 300px) {
  .photo-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}
.photo-card, .photo-choose {
  position: relative;
  min-width: 0;
  aspect-ratio: 1;
  border-radius: 10px;
  background: var(--nav);
}
.photo-choose, .drop-prompt {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 6px;
  border: 1px dashed var(--border-strong);
  padding: 8px;
  color: var(--text-secondary);
  font-size: 13px;
  font-weight: 500;
  transition: background-color .15s, border-color .15s;
}
.photo-choose.is-empty {
  grid-column: 1 / -1;
  aspect-ratio: auto;
  min-height: 146px;
  padding: 20px 12px;
}
.photo-choose strong { color: var(--ink); font-size: 14px; font-weight: 600; }
.photo-hint { color: var(--text-secondary); font-size: 12px; font-weight: 400; }
.photo-choose:disabled { opacity: .58; }
.photo-choose:enabled:is(:hover, :focus-visible), .drop-prompt {
  color: var(--accent-text);
  border-color: var(--brand-accent);
  background: var(--brand-accent-soft);
}
.drop-prompt {
  position: absolute;
  inset: 0;
  pointer-events: none;
  border-radius: 10px;
  font-size: 14px;
  font-weight: 600;
}
.is-dragging .photo-grid { opacity: 0; }
.photo-card { overflow: hidden; }
.photo-view, .photo-mask {
  position: absolute;
  inset: 0;
  display: grid;
  place-items: center;
  width: 100%;
  height: 100%;
  padding: 0;
  border: 0;
}
.photo-view {
  background: transparent;
  color: var(--text-secondary);
  font-size: 12px;
  cursor: zoom-in;
}
.photo-view :deep(img) {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  object-fit: cover;
}
.photo-badge {
  position: absolute;
  top: 7px;
  right: 7px;
  padding: 2px 7px;
  border-radius: 6px;
  background: var(--float-bg);
  border: 1px solid var(--float-border);
  color: var(--ink);
  font-size: 11px;
  font-weight: 500;
  pointer-events: none;
}
.photo-mask, .photo-remove {
  opacity: 0;
  transition: opacity .15s;
}
.photo-mask {
  background: rgba(28, 25, 23, .48);
  pointer-events: none;
}
.photo-icon {
  display: grid;
  place-items: center;
  width: 38px;
  height: 38px;
  padding: 0;
  border: none;
  border-radius: 50%;
  background: rgba(28, 25, 23, .55);
  color: white;
}
.has-remove .photo-mask .photo-icon { transform: translateX(-22px); }
.photo-remove {
  position: absolute;
  top: 50%;
  left: calc(50% + 3px);
  transform: translateY(-50%);
}
.photo-card:is(:hover, :focus-within) :is(.photo-mask, .photo-remove) { opacity: 1; }
.photo-view:focus-visible { outline-offset: -3px; }
.photo-view:focus-visible .photo-icon, .photo-remove:focus-visible { outline: 2px solid white; }
.photo-remove:enabled:hover { background: var(--danger); }
@media (hover: none), (any-pointer: coarse) {
  .photo-mask { display: none; }
  .photo-remove {
    opacity: 1;
    inset: 4px 4px auto auto;
    transform: none;
    width: 40px;
    height: 40px;
    background: rgba(28, 25, 23, .68);
  }
  .photo-badge { inset: auto auto 6px 6px; }
}
.photo-progress {
  display: flex;
  align-items: center;
  gap: 6px;
  margin-top: 8px;
  padding: 7px 10px;
  border-radius: 8px;
  background: var(--bg-subtle);
  color: var(--text-secondary);
  font-size: 13px;
}
.photo-lightbox {
  display: grid;
  justify-items: center;
  gap: 12px;
  width: fit-content;
  max-width: 96vw;
  padding: 12px;
  background: var(--nav);
  border-radius: 12px;
}
.photo-lightbox :deep(img) { max-height: 78dvh; max-width: 86vw; object-fit: contain; border-radius: 6px; }
@media (prefers-reduced-motion: reduce) {
  .photo-mask, .photo-remove, .photo-choose { transition: none; }
}
</style>
