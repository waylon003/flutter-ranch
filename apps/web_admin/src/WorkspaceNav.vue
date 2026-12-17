<script setup lang="ts">
import { onUnmounted, ref } from 'vue'
import { NDrawer } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import IconGlyph from './ranch/IconGlyph.vue'

const props=defineProps<{ops?:boolean}>()
const open=defineModel<boolean>({required:true})
const {t}=useI18n()
const key=props.ops?'moxton.ops.compact':'moxton.ranch.compact'
const compact=ref(localStorage.getItem(key)==='1')
const small=matchMedia('(max-width:1199px)')
const narrow=ref(small.matches)
function resize(){narrow.value=small.matches;open.value=false}
small.addEventListener('change',resize)
onUnmounted(()=>small.removeEventListener('change',resize))
function toggle(){
  if(narrow.value){open.value=true;return}
  compact.value=!compact.value
  localStorage.setItem(key,compact.value?'1':'0')
}
</script>
<template>
  <aside class="work-nav" :class="{'ops-nav':ops,compact:narrow||compact}">
    <slot/>
    <button class="icon-btn rail-toggle" :aria-label="t(narrow||compact?'expand':'collapse')" :title="t(narrow||compact?'expand':'collapse')" @click="toggle">
      <IconGlyph :name="narrow||compact?'expand':'collapse'"/>
    </button>
  </aside>
  <NDrawer v-model:show="open" placement="left" :width="270">
    <aside class="mobile-nav work-nav" :class="{'ops-nav':ops}" @click="open=false"><slot/></aside>
  </NDrawer>
</template>
