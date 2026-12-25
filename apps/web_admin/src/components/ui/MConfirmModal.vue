<script setup lang="ts">
import { NButton, NModal } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import IconGlyph from '../../ranch/IconGlyph.vue'

const props = withDefaults(defineProps<{
  show: boolean
  title: string
  description?: string
  subject?: string
  action?: string
  actionText?: string
  danger?: boolean
  busy?: boolean
  disabled?: boolean
  error?: string
  confirmTestId?: string
  cancelTestId?: string
}>(), {
  description: undefined,
  subject: undefined,
  action: 'save',
  actionText: undefined,
  danger: false,
  busy: false,
  disabled: false,
  error: '',
  confirmTestId: undefined,
  cancelTestId: 'panel-dialog-cancel-btn',
})

const emit = defineEmits<{
  'update:show': [value: boolean]
  cancel: []
  confirm: []
}>()

const { t } = useI18n()

function handleClose() {
  if (props.busy) return
  emit('update:show', false)
  emit('cancel')
}

function handleConfirm() {
  if (props.busy || props.disabled) return
  emit('confirm')
}
</script>

<template>
  <NModal
    :show="show"
    :mask-closable="!busy"
    :close-on-esc="!busy"
    @update:show="v => { if (!v) handleClose() }"
  >
    <div
      role="dialog"
      aria-modal="true"
      class="panel-dialog m-confirm-modal"
      :aria-label="title"
    >
      <form @submit.prevent="handleConfirm">
        <header class="m-confirm-modal__head">
          <div class="m-confirm-modal__icon" :class="danger ? 'is-danger' : 'is-neutral'" aria-hidden="true">
            <svg viewBox="0 0 20 20" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">
              <path d="M10 3.2 17.4 16H2.6L10 3.2Z" />
              <path d="M10 8v3.5" />
              <circle cx="10" cy="14" r=".6" fill="currentColor" stroke="none" />
            </svg>
          </div>
          <div class="m-confirm-modal__heading">
            <h2>{{ title }}</h2>
            <p v-if="subject" class="m-confirm-modal__subject">{{ subject }}</p>
          </div>
          <button
            type="button"
            class="icon-btn m-confirm-modal__close"
            data-testid="panel-dialog-close-btn"
            :aria-label="t('close')"
            :disabled="busy"
            @click="handleClose"
          >
            <IconGlyph name="close" :size="16" />
          </button>
        </header>

        <div class="m-confirm-modal__body">
          <p v-if="description" class="m-confirm-modal__desc">{{ description }}</p>
          <slot />
          <p v-if="error" role="alert" class="alert">{{ t(error) }}</p>
        </div>

        <footer class="m-confirm-modal__foot">
          <NButton
            :data-testid="cancelTestId"
            :disabled="busy"
            @click="handleClose"
          >
            {{ t('cancel') }}
          </NButton>
          <NButton
            attr-type="submit"
            :type="danger ? 'error' : 'primary'"
            :loading="busy"
            :disabled="busy || disabled"
            :data-testid="confirmTestId"
          >
            {{ actionText ?? t(busy ? 'loading' : action) }}
          </NButton>
        </footer>
      </form>
    </div>
  </NModal>
</template>

<style scoped>
.m-confirm-modal {
  width: min(448px, 94vw);
  border-radius: var(--radius-card);
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  box-shadow: 0 20px 56px rgba(28, 25, 23, 0.14);
  overflow: hidden;
}
.m-confirm-modal__head {
  display: flex;
  align-items: flex-start;
  gap: 12px;
  padding: 20px 22px 12px;
}
.m-confirm-modal__icon {
  width: 36px;
  height: 36px;
  border-radius: 10px;
  display: grid;
  place-items: center;
  flex: none;
}
.m-confirm-modal__icon.is-danger {
  background: var(--danger-bg);
  color: var(--danger);
}
.m-confirm-modal__icon.is-neutral {
  background: var(--brand-accent-soft);
  color: var(--accent-text);
}
.m-confirm-modal__heading {
  flex: 1;
  min-width: 0;
}
.m-confirm-modal__heading h2 {
  margin: 0;
  font-size: 17px;
  font-weight: 650;
  line-height: 1.35;
  color: var(--ink);
}
.m-confirm-modal__subject {
  margin: 4px 0 0;
  font-size: 13px;
  font-weight: 600;
  color: var(--text-secondary);
  overflow-wrap: anywhere;
}
.m-confirm-modal__close {
  flex: none;
  width: 32px;
  height: 32px;
  font-size: 20px;
  color: var(--text-secondary);
}
.m-confirm-modal__body {
  padding: 4px 22px 20px;
  color: var(--text-secondary);
  font-size: 14px;
  line-height: 1.6;
}
.m-confirm-modal__desc {
  margin: 0;
}
.m-confirm-modal__foot {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 10px;
  padding: 14px 22px;
  border-top: 1px solid var(--border-hairline);
  background: var(--nav);
}
</style>
