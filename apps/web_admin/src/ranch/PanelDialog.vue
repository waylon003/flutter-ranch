<script setup lang="ts">
import { ref } from 'vue'
import { NButton, NDrawer, NModal } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { useDirty } from '../guard'
import IconGlyph from './IconGlyph.vue'

const props = withDefaults(
  defineProps<{
    title: string
    busy?: boolean
    error?: string
    action?: string
    danger?: boolean
    wide?: boolean
    drawer?: boolean
    disabled?: boolean
    dirty?: boolean
    submitTestId?: string
  }>(),
  { dirty: undefined },
)
const emit = defineEmits<{ cancel: []; submit: [] }>()
const { t } = useI18n()
const changed = ref(false)
const check = useDirty(() => !!props.action && (props.dirty ?? changed.value), false)
async function cancel() {
  if (!props.busy && (await check())) emit('cancel')
}
function triggerSubmit() {
  if (!props.busy && !props.disabled && props.action) emit('submit')
}
</script>
<template>
  <component
    :is="drawer ? NDrawer : NModal"
    show
    :width="drawer ? 'min(860px,100vw)' : undefined"
    :mask-closable="!action"
    :close-on-esc="!busy"
    @update:show="cancel"
  >
    <!-- vueuc 的焦点循环以第一个 div 为内容容器。保留此根节点，避免输入时焦点跳出。 -->
    <div
      role="dialog"
      aria-modal="true"
      class="panel-dialog"
      :class="{ wide, drawer }"
      :aria-label="title"
      @input="changed = true"
      @change="changed = true"
    >
      <div class="panel-dialog-shell">
        <div class="dialog-head">
          <h2>{{ title }}</h2>
          <button
            type="button"
            data-testid="panel-dialog-close-btn"
            class="icon-btn"
            :aria-label="t('close')"
            :disabled="busy"
            @click="cancel"
          >
            <IconGlyph name="close" :size="17" />
          </button>
        </div>
        <div class="dialog-content">
          <slot />
          <p v-if="error" role="alert" class="alert">{{ t(error) }}</p>
        </div>
        <div v-if="action || $slots.footer" class="dialog-foot">
          <slot name="footer">
            <NButton data-testid="panel-dialog-cancel-btn" :disabled="busy" @click="cancel">
              {{ t('cancel') }}
            </NButton>
            <NButton
              :type="danger ? 'error' : 'primary'"
              :loading="busy"
              :data-testid="submitTestId"
              :disabled="busy || disabled"
              @click="triggerSubmit"
            >
              {{ t(busy ? 'loading' : action!) }}
            </NButton>
          </slot>
        </div>
      </div>
    </div>
  </component>
</template>
<style scoped>
.panel-dialog-shell {
  display: flex;
  flex-direction: column;
  max-height: 92dvh;
}
.drawer .panel-dialog-shell {
  height: 100dvh;
  max-height: 100dvh;
}
</style>
