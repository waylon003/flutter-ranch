<script setup lang="ts">
import { ref } from 'vue'
import { NButton, NModal } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import IconGlyph from './IconGlyph.vue'
defineProps<{url:string;bytes:number}>()
defineEmits<{error:[]}>()
const {t}=useI18n()
const visible=ref(false),scale=ref(1),x=ref(0),y=ref(0),size=ref('')
function loaded(e:Event){const img=e.target as HTMLImageElement;size.value=img.naturalWidth+' × '+img.naturalHeight}
function zoom(delta:number){scale.value=Math.min(12,Math.max(.5,scale.value*delta))}
function drag(e:PointerEvent){if(e.buttons===1){x.value+=e.movementX;y.value+=e.movementY}}
</script>
<template>
<button type="button" class="preview" data-testid="photo-zoom-btn" :aria-label="t('zoomPhoto')" @click="visible=true;scale=1;x=y=0">
<img class="micrograph" :src="url" :alt="t('photo')" @load="loaded" @error="$emit('error')">
<small class="inline-link"><span>{{size}} px · {{(bytes/1024).toFixed(1)}} KB · {{t('zoomPhoto')}}</span><IconGlyph name="arrowUpRight" :size="12" /></small>
</button>
<NModal v-model:show="visible"><div class="lightbox" @wheel.prevent="zoom($event.deltaY<0?1.15:1/1.15)">
<img :src="url" :alt="t('photo')" draggable="false" :style="{transform:'translate('+x+'px,'+y+'px) scale('+scale+')'}" @pointerdown="($event.target as HTMLElement).setPointerCapture($event.pointerId)" @pointermove="drag">
<div class="cluster"><NButton size="small" :aria-label="t('zoomOut')" @click="zoom(.8)"><template #icon><IconGlyph name="minus" :size="14" /></template></NButton>{{Math.round(scale*100)}}%<NButton size="small" :aria-label="t('zoomIn')" @click="zoom(1.25)"><template #icon><IconGlyph name="plus" :size="14" /></template></NButton><NButton size="small" data-testid="photo-close-btn" @click="visible=false">{{t('close')}}</NButton></div>
</div></NModal>
</template>
<style scoped>.preview{background:none;border:none;cursor:zoom-in;display:block;margin:auto}.preview img{width:auto;max-width:100%;max-height:30vh}.lightbox{position:relative;height:100dvh;width:100vw;background:var(--ops);display:grid;place-items:center;overflow:hidden}.lightbox img{max-width:98vw;max-height:90vh;cursor:grab;touch-action:none}.lightbox .cluster{position:absolute;bottom:25px;background:var(--glass);color:white;padding:8px;border-radius:12px}</style>
