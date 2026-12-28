<script setup lang="ts">
import { ref, watch } from 'vue'
import { NButton, NDrawer, type FormInst } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { useDirty } from '../../guard'
import IconGlyph from '../../ranch/IconGlyph.vue'

const props = withDefaults(defineProps<{
  show: boolean
  title: string
  subtitle?: string
  width?: string | number
  wide?: boolean
  modeless?: boolean
  closeOnEsc?: boolean
  busy?: boolean
  error?: string
  action?: string
  actionText?: string
  danger?: boolean
  disabled?: boolean
  dirty?: boolean
  submitTestId?: string
  cancelTestId?: string
  closeTestId?: string
  formRef?: FormInst | null
}>(), {
  subtitle: undefined,
  width: undefined,
  wide: false,
  closeOnEsc: true,
  busy: false,
  error: '',
  action: undefined,
  actionText: undefined,
  danger: false,
  disabled: false,
  dirty: undefined,
  submitTestId: undefined,
  cancelTestId: 'panel-dialog-cancel-btn',
  closeTestId: 'panel-dialog-close-btn',
  formRef: null,
})

const emit = defineEmits<{
  'update:show': [value: boolean]
  cancel: []
  submit: []
}>()

const { t } = useI18n()
const changed = ref(false)

watch(() => props.show, visible => {
  if (!visible) changed.value = false
})

const checkDirty = useDirty(() => props.show && !!(props.action || props.actionText) && (props.dirty ?? changed.value), false)

async function handleClose() {
  if (props.busy) return
  if (!(await checkDirty())) return
  changed.value = false
  emit('update:show', false)
  emit('cancel')
}

async function handleSubmit() {
  if (props.busy || props.disabled || (!props.action && !props.actionText)) return
  if (props.formRef) {
    try {
      await props.formRef.validate()
    } catch {
      return
    }
  }
  emit('submit')
}
</script>

<template>
  <NDrawer
    :show="show"
    placement="right"
    :show-mask="!modeless"
    :block-scroll="!modeless"
    :trap-focus="!modeless"
    :width="width ?? (wide ? 'min(680px, 100vw)' : 'min(520px, 100vw)')"
    :mask-closable="!modeless && !(action || actionText) && !busy"
    :close-on-esc="closeOnEsc && !busy"
    @update:show="v => { if (!v) void handleClose() }"
  >
    <div
      role="dialog"
      :aria-modal="!modeless"
      class="panel-dialog drawer m-form-drawer"
      :aria-label="title"
      @input="changed = true"
      @change="changed = true"
    >
      <div class="m-form-drawer__form">
        <header class="m-form-drawer__head">
          <div class="m-form-drawer__title-group">
            <div class="m-form-drawer__title-row">
              <h2>{{ title }}</h2>
              <slot name="header-extra" />
            </div>
            <p v-if="subtitle" class="m-form-drawer__subtitle">{{ subtitle }}</p>
          </div>
          <button
            type="button"
            class="icon-btn m-form-drawer__close"
            :data-testid="closeTestId"
            :aria-label="t('close')"
            :disabled="busy"
            @click="handleClose"
          >
            <IconGlyph name="close" :size="17" />
          </button>
        </header>

        <div class="dialog-content m-form-drawer__body">
          <slot />
          <p v-if="error" role="alert" class="alert m-form-drawer__error">{{ t(error) }}</p>
        </div>

        <footer v-if="action || actionText || $slots.footer" class="m-form-drawer__foot">
          <slot name="footer">
            <NButton
              :data-testid="cancelTestId"
              :disabled="busy"
              @click="handleClose"
            >
              {{ t('cancel') }}
            </NButton>
            <NButton
              :type="danger ? 'error' : 'primary'"
              :loading="busy"
              :disabled="busy || disabled"
              :data-testid="submitTestId"
              @click="handleSubmit"
            >
              {{ actionText ?? t(busy ? 'loading' : action!) }}
            </NButton>
          </slot>
        </footer>
      </div>
    </div>
  </NDrawer>
</template>

<style scoped>
.m-form-drawer {
  width: 100%;
  height: 100%;
  border-radius: 0;
  background: var(--bg-surface);
  color: var(--ink);
  display: flex;
  flex-direction: column;
}
.m-form-drawer__form {
  display: flex;
  flex-direction: column;
  height: 100dvh;
  max-height: 100dvh;
}
.m-form-drawer__head {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 16px;
  padding: 20px 24px 16px;
  border-bottom: 1px solid var(--border-hairline);
  flex-shrink: 0;
  background: var(--bg-surface);
}
.m-form-drawer__title-group {
  min-width: 0;
  flex: 1;
}
.m-form-drawer__title-row {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 10px;
}
.m-form-drawer__title-row h2 {
  margin: 0;
  font-size: 18px;
  font-weight: 650;
  color: var(--ink);
  line-height: 1.35;
}
.m-form-drawer__subtitle {
  margin: 4px 0 0;
  font-size: 13px;
  color: var(--text-secondary);
  line-height: 1.45;
  overflow-wrap: anywhere;
}
.m-form-drawer__close {
  flex: none;
  width: 34px;
  height: 34px;
  font-size: 22px;
  color: var(--text-secondary);
}
@media (pointer: coarse), (max-width: 1180px) {
  .m-form-drawer__head { padding: 14px 16px; }
  .m-form-drawer__close { width: 44px; height: 44px; min-width: 44px; min-height: 44px; }
}
.m-form-drawer__body {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 20px 24px;
}
.m-form-drawer__error {
  margin-top: 16px;
}
.m-form-drawer__foot {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 10px;
  padding: 14px 24px;
  border-top: 1px solid var(--border-hairline);
  background: var(--nav);
  flex-shrink: 0;
}
@media (max-width: 640px) {
  .m-form-drawer__head,
  .m-form-drawer__body,
  .m-form-drawer__foot {
    padding-inline: 16px;
  }
}
</style>
