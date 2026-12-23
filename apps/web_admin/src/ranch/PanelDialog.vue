<script setup lang="ts">
import {ref} from 'vue'
import {NModal,NDrawer} from 'naive-ui'
import {useI18n} from 'vue-i18n'
import {useDirty} from '../guard'
const props=withDefaults(defineProps<{title:string;busy?:boolean;error?:string;action?:string;danger?:boolean;wide?:boolean;drawer?:boolean;disabled?:boolean;dirty?:boolean;submitTestId?:string}>(),{dirty:undefined})
const emit = defineEmits<{ cancel: []; submit: [] }>()
const {t}=useI18n()
const changed=ref(false)
const check=useDirty(()=>!!props.action && (props.dirty??changed.value),false)
async function cancel(){if(!props.busy && await check())emit('cancel')}
</script>
<template>
 <component :is="drawer?NDrawer:NModal" show :width="drawer?'min(860px,100vw)':undefined" :mask-closable="!action" :close-on-esc="!busy" @update:show="cancel">
 <!-- vueuc 的焦点循环以第一个 div 为内容容器。保留此根节点，避免输入时焦点跳出。 -->
 <div role="dialog" aria-modal="true" class="panel-dialog" :class="{wide,drawer}" :aria-label="title" @input="changed=true" @change="changed=true">
    <form @submit.prevent="!busy && !disabled && action && emit('submit')">
      <div class="dialog-head">
        <h2>{{ title }}</h2>
        <button type="button" data-testid="panel-dialog-close-btn" class="icon-btn" :aria-label="t('close')" :disabled="busy" @click="cancel">×</button>
      </div>
      <div class="dialog-content">
        <slot />
        <p v-if="error" role="alert" class="alert">{{ t(error) }}</p>
      </div>
      <div v-if="action || $slots.footer" class="dialog-foot">
        <slot name="footer">
          <button class="btn" type="button" data-testid="panel-dialog-cancel-btn" :disabled="busy" @click="cancel">{{ t('cancel') }}</button>
          <button class="btn" :class="danger ? 'destructive' : 'primary'" type="submit" :data-testid="submitTestId" :disabled="busy || disabled">{{ t(busy ? 'loading' : action!) }}</button>
        </slot>
      </div>
    </form>
  </div></component>
</template>
