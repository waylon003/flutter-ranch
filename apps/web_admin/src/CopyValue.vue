<script setup lang="ts">
import {useMessage} from 'naive-ui'
import {useI18n} from 'vue-i18n'
const props=defineProps<{value?:string|null;short?:boolean;label?:string}>()
const {t}=useI18n(),toast=useMessage()
async function copy(){try{await navigator.clipboard.writeText(props.value!);toast.success(t('copied'))}catch{toast.error(t('loadError'))}}
</script>
<template><span v-if="value" class="copy" :title="value">{{label||(short?value.slice(0,8):value)}} <button type="button" class="icon-btn" :aria-label="t('copyVal')" @click="copy"><svg width="15" height="15" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6"><rect x="6" y="6" width="11" height="11" rx="2"/><path d="M13 4V2H2v11h2"/></svg></button></span><span v-else>—</span></template>
<style scoped>.copy{overflow-wrap:anywhere}.icon-btn{vertical-align:middle;padding:4px}</style>
