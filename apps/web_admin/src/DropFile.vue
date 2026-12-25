<script setup lang="ts">
import {shallowRef} from 'vue'
import {NUpload,NUploadDragger,type UploadFileInfo} from 'naive-ui'
import {useI18n} from 'vue-i18n'
import IconGlyph from './ranch/IconGlyph.vue'
const props=defineProps<{accept:string;disabled?:boolean;multiple?:boolean}>()
const emit=defineEmits<{files:[list:File[]]}>()
const {t}=useI18n()
const files=shallowRef<UploadFileInfo[]>([])
function change(list:UploadFileInfo[]){
 files.value=props.multiple?list.slice(0,5):list.slice(-1)
 emit('files',files.value.flatMap(f=>f.file?[f.file]:[]))}
</script>
<template>
 <NUpload :accept="accept" :disabled="disabled" :multiple="multiple" :default-upload="false" :file-list="files" :max="multiple?5:undefined" :show-file-list="true" @update:file-list="change">
 <NUploadDragger><strong class="inline-link"><IconGlyph name="upload" :size="16" /><span>{{ t('drop') }}</span></strong><div class="muted">{{accept}}</div></NUploadDragger>
 </NUpload><small v-for="file in files" :key="file.id">{{file.name}} · {{((file.file?.size||0)/1024).toFixed(1)}} KB </small>
</template>
