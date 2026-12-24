<script setup lang="ts">
defineOptions({name:"FieldChoice"})
import {cloneVNode,computed,ref,useAttrs,type VNode} from 'vue'
import {NSelect,type SelectOption} from 'naive-ui'
import {useI18n} from 'vue-i18n'
const props=defineProps<{modelValue?:string|null;items:readonly (string|{id:string;name:string})[];prefix?:string;empty?:string;nullable?:boolean;tag?:boolean;raw?:boolean}>()
const emit=defineEmits<{ 'update:modelValue':[value:string]; change:[value:string] }>()
const {t}=useI18n()
const attrs=useAttrs()
const selectRef=ref<{ $el: HTMLElement }|null>(null)
const options=computed(()=>props.items.map(x=>typeof x==='string'?{label:props.raw?x:t((props.prefix||'')+x),value:x}:{label:x.name,value:x.id}))
function renderOption({ node, option }: { node: VNode; option: SelectOption }) {
  const testId = typeof attrs['data-testid'] === 'string' ? `${attrs['data-testid']}-option-${String(option.value)}` : undefined
  return testId ? cloneVNode(node, { 'data-testid': testId }) : node
}
function change(v:string|null){
 const value=v??(props.nullable?null:'')
 emit('update:modelValue',value!);emit('change',value!)
 selectRef.value?.$el.dispatchEvent(new Event('change',{bubbles:true}))
}
</script>
<template>
 <NSelect ref="selectRef" :value="modelValue||null" :options="options" :render-option="renderOption" :filterable="tag||items.length>3" :tag="tag" :clearable="!!empty" :placeholder="empty?t(empty):undefined" @update:value="change"/>
</template>
