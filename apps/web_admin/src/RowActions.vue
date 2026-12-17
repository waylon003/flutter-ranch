<script setup lang="ts">
import {computed,h} from 'vue'
import {NDropdown} from 'naive-ui'
import {useI18n} from 'vue-i18n'
const props=defineProps<{items:string[];danger?:string[];disabled?:boolean}>()
defineEmits<{select:[key:string]}>()
const {t}=useI18n()
const options=computed(()=>props.items.map(key=>({
  key, label:()=>h('span',{class:props.danger?.includes(key)?'danger':''},t(key))
})))
</script>
<template>
  <NDropdown trigger="click" placement="bottom-end" :options="options" :disabled="disabled" @select="$emit('select',$event)">
    <button type="button" class="icon-btn row-more" :disabled="disabled" :aria-label="t('rowMore')" :title="t('rowMore')">···</button>
  </NDropdown>
</template>
