<script setup lang="ts">
import { onUnmounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { useAdmin } from './admin'
import { saveFile, saveVideo, verifiedBlob, type SignedDownload } from '../ranch/media'
import PhotoViewer from '../ranch/PhotoViewer.vue'
import PanelDialog from '../ranch/PanelDialog.vue'

const props = defineProps<{ path:string; label:string; file:string; videoBytes?: number }>()
const { api } = useAdmin()
const { t } = useI18n()
const bytes=ref(0)
const open = ref(false), url = ref(''), busy = ref(false), failed = ref(false)
let controller:AbortController | undefined
function clear() {
  controller?.abort()
  if (url.value.startsWith('blob:')) URL.revokeObjectURL(url.value)
  url.value=''
  failed.value=false
}
function close() { clear(); open.value=false }
onUnmounted(clear)
const sign = () => api<SignedDownload>(props.path)
async function request(download=false) {
  if (busy.value) return
  if (!download) clear()
  const ctrl = controller = new AbortController()
  busy.value = true
  failed.value = false
  open.value = true
  try {
    if (props.videoBytes != null) {
      if (download) await saveVideo(props.file, props.videoBytes, sign, ctrl.signal)
      else {
        const link = await sign()
        if (!ctrl.signal.aborted) url.value = link.download_url
      }
    } else {
      const blob = await verifiedBlob(await sign(), ctrl.signal)
      if (ctrl.signal.aborted) return
      bytes.value=blob.size
      if (download) saveFile(blob,props.file)
      else url.value = URL.createObjectURL(blob)
    }
  } catch (e) {
    if (!(e instanceof DOMException && e.name==='AbortError')) failed.value = true
  } finally { busy.value = false }
}
</script>
<template>
  <button type="button" class="text-btn" :aria-pressed="open" @click="request()">{{ label }}</button>
  <PanelDialog v-if="open" :title="label" wide :error="failed?'mediaError':''" @cancel="close">
    <p class="muted">{{ t('privateNotice') }}</p>
    <video v-if="url && videoBytes!=null" :src="url" controls muted autoplay playsinline crossorigin="anonymous" class="recording" @error="failed=true"></video>
    <PhotoViewer v-else-if="url" :url="url" :bytes="bytes" @error="failed=true"/>
    <p v-if="busy">{{ t('loading') }}</p>
    <template #footer>
      <button type="button" class="btn" :disabled="busy" @click="request()">{{ t('signatureRetry') }}</button>
      <button type="button" class="btn primary" :disabled="busy || !url" @click="request(true)">{{ t('download') }}</button>
    </template>
  </PanelDialog>
</template>
