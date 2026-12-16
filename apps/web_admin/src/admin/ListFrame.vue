<script setup lang="ts">
import { useI18n } from 'vue-i18n'
import type { Listing } from './admin'
import {watch} from 'vue'
import {useMessage} from 'naive-ui'
import EmptyState from '../EmptyState.vue'
const props=defineProps<{ list: Listing<unknown>; busy: boolean; error: string; notice?: string;filtered?:boolean }>()
defineEmits<{ change:[page:number];clear:[] }>()
const { t } = useI18n()
const toast=useMessage()
watch(()=>props.notice,n=>{if(n)toast.success(n)})
</script>
<template>

  <p v-if="error" class="alert" role="alert">{{ t(error) }}</p>
  <div class="table-wrap" :aria-busy="busy"><slot /></div>
  <EmptyState v-if="!list.items.length&&!error" :filtered="filtered" :busy="busy" @clear="$emit('clear')"/>
  <div class="cluster pager">
    <small class="mr-auto">{{ t('listTotal',{n:list.total}) }}</small>
    <template v-if="list.total > list.page_size || list.page > 1">
      <button class="btn" :disabled="busy || list.page <= 1" @click="$emit('change',list.page-1)">{{ t('previous') }}</button>
      <span>{{ list.page }} / {{ Math.max(1,Math.ceil(list.total/list.page_size)) }}</span>
      <button class="btn" :disabled="busy || list.page*list.page_size >= list.total" @click="$emit('change',list.page+1)">{{ t('next') }}</button>
    </template>
  </div>
</template>
