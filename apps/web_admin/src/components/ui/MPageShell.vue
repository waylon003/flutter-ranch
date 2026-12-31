<script setup lang="ts">
import { useI18n } from 'vue-i18n'
import PageActions from '../../PageActions.vue'

export interface PageKpiItem {
  key: string
  label: string
  value: string | number
  hint?: string
  tone?: 'default' | 'accent' | 'success' | 'warning' | 'danger' | 'info'
  active?: boolean
  clickable?: boolean
  testId?: string
}

withDefaults(defineProps<{
  title?: string
  subtitle?: string
  standalone?: boolean
  busy?: boolean
  error?: string
  refreshTestId?: string
  kpis?: PageKpiItem[]
  frameless?: boolean
}>(), {
  title: undefined,
  subtitle: undefined,
  standalone: false,
  busy: false,
  error: '',
  refreshTestId: undefined,
  kpis: () => [],
  frameless: false,
})

const emit = defineEmits<{
  refresh: []
  kpiClick: [item: PageKpiItem]
}>()

const { t } = useI18n()
</script>

<template>
  <PageActions v-if="!standalone" :busy="busy" :refresh-test-id="refreshTestId" @refresh="emit('refresh')">
    <slot name="actions" />
  </PageActions>

  <div class="m-page-shell">
    <header v-if="standalone && title" class="m-page-shell__header">
      <div class="m-page-shell__titles">
        <h1>{{ title }}</h1>
        <p v-if="subtitle" class="m-page-shell__subtitle">{{ subtitle }}</p>
      </div>
      <div class="m-page-shell__actions cluster">
        <slot name="actions" />
      </div>
    </header>

    <p v-else-if="subtitle" class="m-page-shell__lead">{{ subtitle }}</p>

    <section
      v-if="kpis.length"
      class="m-kpi-strip"
      :style="{ '--kpi-cols': Math.min(kpis.length, 4) }"
      :aria-label="t('summaryLabel')"
    >
      <component
        :is="item.clickable !== false ? 'button' : 'div'"
        v-for="item in kpis"
        :key="item.key"
        :type="item.clickable !== false ? 'button' : undefined"
        class="m-kpi-card"
        :class="[
          item.tone ? 'is-' + item.tone : '',
          { 'is-active': item.active, 'is-clickable': item.clickable !== false },
        ]"
        :aria-pressed="item.clickable !== false ? !!item.active : undefined"
        :data-testid="item.testId"
        @click="item.clickable !== false && emit('kpiClick', item)"
      >
        <span class="m-kpi-card__top">
          <span class="m-kpi-card__dot" aria-hidden="true" />
          <span class="m-kpi-card__label">{{ item.label }}</span>
        </span>
        <strong class="m-kpi-card__value">{{ item.value }}</strong>
        <span v-if="item.hint" class="m-kpi-card__hint">{{ item.hint }}</span>
      </component>
    </section>

    <p v-if="error" class="alert m-page-shell__error" role="alert">{{ t(error) }}</p>

    <section class="m-page-shell__body" :class="frameless ? 'is-frameless' : 'm-surface-card'">
      <div v-if="$slots.tabs" class="m-page-shell__tabs">
        <slot name="tabs" />
      </div>

      <div v-if="$slots.filters || $slots['toolbar-end']" class="m-page-shell__toolbar">
        <div class="m-page-shell__filters">
          <slot name="filters" />
        </div>
        <div v-if="$slots['toolbar-end']" class="m-page-shell__toolbar-end">
          <slot name="toolbar-end" />
        </div>
      </div>

      <slot />

      <div v-if="$slots.footer" class="m-page-shell__footer">
        <slot name="footer" />
      </div>
    </section>
  </div>
</template>

<style scoped>
.m-page-shell {
  flex: 1;
  display: flex;
  flex-direction: column;
  gap: 16px;
  min-width: 0;
}
.m-page-shell__header,
.m-page-shell__lead,
.m-kpi-strip,
.m-page-shell__error {
  flex: none;
}
.m-page-shell__header {
  display: flex;
  align-items: flex-end;
  justify-content: space-between;
  gap: 16px;
  flex-wrap: wrap;
}
.m-page-shell__titles h1 {
  margin: 0;
  font-size: 26px;
  font-weight: 650;
  color: var(--ink);
}
.m-page-shell__subtitle,
.m-page-shell__lead {
  margin: -8px 0 0;
  font-size: 13.5px;
  color: var(--text-secondary);
  line-height: 1.55;
  max-width: 78ch;
}
.m-page-shell__subtitle {
  margin-top: 4px;
}

.m-kpi-strip {
  display: grid;
  grid-template-columns: repeat(var(--kpi-cols, 4), minmax(0, 1fr));
  gap: 12px;
}
.m-kpi-card {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 6px;
  padding: 15px 18px;
  text-align: left;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  transition: border-color 150ms var(--ease-ui), background-color 150ms var(--ease-ui), transform 150ms var(--ease-ui);
}
.m-kpi-card.is-clickable {
  cursor: pointer;
}
.m-kpi-card.is-clickable:hover {
  border-color: var(--border-strong);
  background: var(--bg-elevated);
  transform: translateY(-1px);
}
.m-kpi-card.is-active {
  border-color: var(--brand-accent);
  background: var(--brand-accent-soft);
  box-shadow: 0 0 0 1px var(--brand-accent-border);
}
.m-kpi-card__top {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  color: var(--text-secondary);
  font-size: 12.5px;
  font-weight: 550;
}
.m-kpi-card__dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--border-strong);
  flex: none;
}
.m-kpi-card.is-accent .m-kpi-card__dot { background: var(--brand-accent); }
.m-kpi-card.is-success .m-kpi-card__dot { background: var(--success); }
.m-kpi-card.is-warning .m-kpi-card__dot { background: var(--warning); }
.m-kpi-card.is-danger .m-kpi-card__dot { background: var(--danger); }
.m-kpi-card.is-info .m-kpi-card__dot { background: var(--info); }
.m-kpi-card__value {
  font-size: 26px;
  line-height: 1.2;
  font-weight: 700;
  color: var(--ink);
  font-variant-numeric: tabular-nums;
  letter-spacing: -0.02em;
}
.m-kpi-card.is-active .m-kpi-card__value {
  color: var(--accent-text);
}
.m-kpi-card__hint {
  font-size: 12px;
  color: var(--text-muted);
  line-height: 1.35;
}

.m-page-shell__error {
  margin: 0;
}

.m-surface-card {
  flex: 1;
  display: flex;
  flex-direction: column;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  padding: 20px 22px;
  box-shadow: var(--shadow-card);
  min-width: 0;
}
.m-surface-card > .m-page-shell__tabs,
.m-surface-card > .m-page-shell__toolbar,
.m-surface-card > .m-page-shell__footer {
  flex: none;
}
.m-surface-card > :deep(.pager) {
  margin-top: auto;
  padding-top: 16px;
}
.m-surface-card > :deep(.m-data-table) {
  flex: 1 0 auto;
  display: flex;
  flex-direction: column;
}
.m-surface-card > :deep(.m-data-table .m-data-table__empty) {
  flex: 1 0 auto;
}
.m-surface-card > :deep(.empty) {
  flex: 1 0 auto;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 10px;
}
.m-page-shell__body.is-frameless {
  flex: 1;
  display: flex;
  flex-direction: column;
  gap: 16px;
  min-width: 0;
}
.m-page-shell__body.is-frameless > :deep(:is(.tx-root, .budget-root, .bva-root, .acc-root, .recon-root)) {
  flex: 1;
  display: flex;
  flex-direction: column;
  gap: 16px;
}
.m-page-shell__body.is-frameless > :deep(:is(.tx-root, .budget-root, .bva-root, .recon-root) > section.m-surface-card:last-of-type),
.m-page-shell__body.is-frameless > :deep(section.m-surface-card:last-of-type) {
  flex: 1;
  display: flex;
  flex-direction: column;
}
.m-page-shell__tabs {
  margin-bottom: 16px;
}
.m-page-shell__body.is-frameless .m-page-shell__tabs {
  margin-bottom: 0;
}
.m-page-shell__toolbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
  margin-bottom: 16px;
}
.m-page-shell__body.is-frameless .m-page-shell__toolbar {
  margin-bottom: 0;
  padding: 14px 16px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
}
.m-page-shell__filters {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
  flex: 1;
  min-width: 0;
}
.m-page-shell__filters :deep(.n-select) {
  width: 168px;
  max-width: 100%;
}
.m-page-shell__toolbar-end {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
  margin-left: auto;
}
.m-page-shell__footer {
  margin-top: 14px;
}

@media (max-width: 960px) {
  .m-kpi-strip {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}
@media (max-width: 640px) {
  .m-surface-card {
    padding: 16px;
  }
  .m-kpi-card {
    padding: 13px 14px;
  }
  .m-kpi-card__value {
    font-size: 22px;
  }
  .m-page-shell__toolbar-end {
    margin-left: 0;
  }
  .m-page-shell__filters :deep(.n-select) {
    flex: 1 1 140px;
    width: auto;
  }
}
</style>
