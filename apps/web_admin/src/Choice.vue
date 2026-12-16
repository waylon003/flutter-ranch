<script setup lang="ts">
defineOptions({name:"FieldChoice"})
import {computed,ref} from 'vue'
import {NSelect} from 'naive-ui'
import {useI18n} from 'vue-i18n'
const props=defineProps<{modelValue?:string|null;items:readonly (string|{id:string;name:string})[];prefix?:string;empty?:string;nullable?:boolean;tag?:boolean;raw?:boolean}>()
const emit=defineEmits<{ 'update:modelValue':[value:string]; change:[value:string] }>()
const {t}=useI18n()
const selectRef=ref<{ $el: HTMLElement }|null>(null)
const options=computed(()=>props.items.map(x=>typeof x==='string'?{label:props.raw?x:t((props.prefix||'')+x),value:x}:{label:x.name,value:x.id}))
function change(v:string|null){
 const value=v??(props.nullable?null:'')
 emit('update:modelValue',value!);emit('change',value!)
 selectRef.value?.$el.dispatchEvent(new Event('change',{bubbles:true}))
}
</script>
<template>
 <NSelect ref="selectRef" :value="modelValue||null" :options="options" :filterable="tag||items.length>5" :tag="tag" :clearable="!!empty" :placeholder="empty?t(empty):undefined" @update:value="change"/>
</template>
