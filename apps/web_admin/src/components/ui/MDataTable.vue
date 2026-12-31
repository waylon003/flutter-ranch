<script lang="ts">
import { h, type VNodeChild } from 'vue'

export interface CellStackOptions {
  mono?: boolean
  caption?: string
  badge?: VNodeChild
  onClick?: () => void
  testId?: string
}

export function renderCellStack(
  primary: string,
  secondary?: string | null,
  options: CellStackOptions = {},
): VNodeChild {
  const titleNode = options.onClick
    ? h(
        'button',
        {
          type: 'button',
          class: ['m-cell-link', options.mono ? 'mono' : ''],
          'data-testid': options.testId,
          onClick: options.onClick,
        },
        primary,
      )
    : h('span', { class: ['m-cell-primary', options.mono ? 'mono' : ''] }, primary)

  return h('div', { class: 'm-cell-stack' }, [
    h('div', { class: 'm-cell-head' }, [titleNode, options.badge ?? null]),
    secondary ? h('div', { class: 'm-cell-secondary' }, secondary) : null,
    options.caption ? h('div', { class: 'm-cell-caption' }, options.caption) : null,
  ])
}

export function renderNumCell(
  value: string | number | null | undefined,
  options: { empty?: string; tone?: 'default' | 'muted' | 'success' | 'danger'; suffix?: string } = {},
): VNodeChild {
  const empty = options.empty ?? '—'
  const isEmpty = value === null || value === undefined || value === ''
  const text = isEmpty ? empty : `${value}${options.suffix ? ' ' + options.suffix : ''}`
  const toneClass = isEmpty
    ? 'is-muted'
    : options.tone && options.tone !== 'default'
      ? `is-${options.tone}`
      : ''
  return h('span', { class: ['m-cell-num', toneClass] }, text)
}
</script>

<script setup lang="ts" generic="T extends object">
import { computed, type HTMLAttributes } from 'vue'
import {
  NButton,
  NDataTable,
  NSkeleton,
  type DataTableColumns,
  type DataTableCreateSummary,
  type DataTableProps,
  type DataTableRowKey,
} from 'naive-ui'
import { useI18n } from 'vue-i18n'
import IconGlyph from '../../ranch/IconGlyph.vue'

const props = withDefaults(defineProps<{
  columns: DataTableColumns<T>
  data: T[]
  rowKey?: (row: T) => DataTableRowKey
  rowProps?: (row: T, index: number) => HTMLAttributes & Record<string, unknown>
  rowClassName?: string | ((row: T, index: number) => string)
  loading?: boolean
  filtered?: boolean
  emptyLabel?: string
  emptyIcon?: string
  scrollX?: number | string
  size?: 'small' | 'medium' | 'large'
  striped?: boolean
  checkedRowKeys?: DataTableRowKey[]
  summary?: DataTableCreateSummary<T>
  summaryPlacement?: 'top' | 'bottom'
  skeletonRows?: number
}>(), {
  rowKey: undefined,
  rowProps: undefined,
  rowClassName: undefined,
  loading: false,
  filtered: false,
  emptyLabel: undefined,
  emptyIcon: 'document',
  scrollX: undefined,
  size: 'medium',
  striped: false,
  checkedRowKeys: undefined,
  summary: undefined,
  summaryPlacement: 'bottom',
  skeletonRows: 5,
})

const emit = defineEmits<{
  clear: []
  'update:checkedRowKeys': [keys: DataTableRowKey[]]
}>()

const { t } = useI18n()

const showSkeleton = computed(() => props.loading && props.data.length === 0)
const showEmpty = computed(() => !props.loading && props.data.length === 0)

const tableColumns = computed(() => props.columns as unknown as DataTableProps['columns'])
const tableData = computed(() => props.data as unknown as DataTableProps['data'])
const tableRowKey = computed(() => props.rowKey as unknown as DataTableProps['rowKey'])
const tableRowProps = computed(() => props.rowProps as unknown as DataTableProps['rowProps'])
const tableRowClassName = computed(() => props.rowClassName as unknown as DataTableProps['rowClassName'])
const tableSummary = computed(() => props.summary as unknown as DataTableProps['summary'])
</script>

<template>
  <div class="m-data-table table-wrap" :aria-busy="loading || undefined">
    <div v-if="showSkeleton" class="m-data-table__skeleton" aria-hidden="true">
      <div class="m-data-table__skeleton-head">
        <NSkeleton height="14px" width="20%" :sharp="false" />
        <NSkeleton height="14px" width="16%" :sharp="false" />
        <NSkeleton height="14px" width="14%" :sharp="false" />
        <NSkeleton height="14px" width="12%" :sharp="false" />
      </div>
      <div v-for="idx in skeletonRows" :key="idx" class="m-data-table__skeleton-row">
        <div class="m-data-table__skeleton-stack">
          <NSkeleton height="15px" width="58%" :sharp="false" />
          <NSkeleton height="12px" width="36%" :sharp="false" />
        </div>
        <NSkeleton height="14px" width="70%" :sharp="false" />
        <NSkeleton height="22px" width="68px" round />
        <NSkeleton height="14px" width="54%" :sharp="false" />
      </div>
    </div>

    <div v-else-if="showEmpty" class="m-data-table__empty empty">
      <div class="m-data-table__empty-icon">
        <IconGlyph :name="emptyIcon" />
      </div>
      <p>{{ t(filtered ? 'emptyFilter' : (emptyLabel || 'emptyList')) }}</p>
      <NButton
        v-if="filtered"
        size="small"
        data-testid="empty-clear-filters-btn"
        @click="emit('clear')"
      >
        {{ t('clearFilters') }}
      </NButton>
      <slot v-else name="empty-action" />
    </div>

    <NDataTable
      v-else
      :columns="tableColumns"
      :data="tableData"
      :row-key="tableRowKey"
      :row-props="tableRowProps"
      :row-class-name="tableRowClassName"
      :loading="loading"
      :bordered="false"
      :single-line="true"
      :bottom-bordered="false"
      :striped="striped"
      :size="size"
      :scroll-x="scrollX"
      :checked-row-keys="checkedRowKeys"
      :summary="tableSummary"
      :summary-placement="summaryPlacement"
      @update:checked-row-keys="keys => emit('update:checkedRowKeys', keys)"
    />
  </div>
</template>

<style scoped>
.m-data-table {
  width: 100%;
  background: var(--bg-surface);
  border-radius: 10px;
}

/* Override legacy workspace.css .table-wrap rules so NDataTable stays crisp and border-free vertically */
.m-data-table :deep(.n-data-table) {
  font-variant-numeric: tabular-nums;
}
.m-data-table :deep(.n-data-table-wrapper) {
  border: none;
  border-radius: 10px;
}
.m-data-table :deep(.n-data-table-th) {
  background: var(--nav);
  color: var(--text-secondary);
  font-size: 12px;
  font-weight: 600;
  letter-spacing: 0.02em;
  border-bottom: 1px solid var(--border-hairline);
  border-right: none !important;
  border-left: none !important;
  padding: 11px 16px;
}
.m-data-table :deep(.n-data-table-td) {
  background: var(--bg-surface);
  color: var(--ink);
  border-bottom: 1px solid var(--border-hairline);
  border-right: none !important;
  border-left: none !important;
  padding: 14px 16px;
  max-width: none;
  min-width: 0;
  white-space: normal;
  vertical-align: middle;
}
.m-data-table :deep(.n-data-table-tr .n-data-table-td) {
  transition: background-color 150ms var(--ease-ui);
}
.m-data-table :deep(.n-data-table-tr:hover .n-data-table-td) {
  background: var(--bg-hover);
}
.m-data-table :deep(.n-data-table-tr:last-child .n-data-table-td) {
  border-bottom: none;
}
.m-data-table :deep(.n-data-table-td--selection),
.m-data-table :deep(.n-data-table-th--selection) {
  width: 44px;
  min-width: 44px !important;
  padding-inline: 10px;
}
.m-data-table :deep(.n-data-table-td--fixed-left),
.m-data-table :deep(.n-data-table-th--fixed-left) {
  background: var(--bg-surface);
}
.m-data-table :deep(.n-data-table-th--fixed-left) {
  background: var(--nav);
}
.m-data-table :deep(.n-data-table-summary .n-data-table-td) {
  background: var(--nav);
  font-weight: 650;
  border-top: 1px solid var(--border-default);
}

/* Shared two-line stack & tabular number cell typography */
.m-data-table :deep(.m-cell-stack) {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
}
.m-data-table :deep(.m-cell-head) {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
  min-width: 0;
}
.m-data-table :deep(.m-cell-primary) {
  font-weight: 600;
  color: var(--ink);
  line-height: 1.4;
  overflow-wrap: anywhere;
}
.m-data-table :deep(.m-cell-link) {
  padding: 0;
  border: 0;
  background: transparent;
  font: inherit;
  font-weight: 600;
  color: var(--ink);
  text-align: left;
  line-height: 1.4;
  cursor: pointer;
  transition: color 150ms var(--ease-ui);
}
.m-data-table :deep(.m-cell-link:hover) {
  color: var(--accent-text);
  text-decoration: none;
}
.m-data-table :deep(.m-cell-secondary) {
  font-size: 12.5px;
  color: var(--text-muted);
  line-height: 1.4;
  overflow-wrap: anywhere;
}
.m-data-table :deep(.m-cell-caption) {
  font-size: 12px;
  color: var(--text-secondary);
  line-height: 1.35;
}
.m-data-table :deep(.m-cell-num) {
  display: inline-block;
  font-variant-numeric: tabular-nums;
  font-weight: 550;
  white-space: nowrap;
}
.m-data-table :deep(.m-cell-num.is-muted) {
  color: var(--text-muted);
  font-weight: 400;
}
.m-data-table :deep(.m-cell-num.is-success) {
  color: var(--success);
}
.m-data-table :deep(.m-cell-num.is-danger) {
  color: var(--danger);
}

.m-data-table__skeleton {
  display: grid;
  gap: 0;
}
.m-data-table__skeleton-head {
  display: grid;
  grid-template-columns: 2fr 1fr 1fr 1fr;
  gap: 16px;
  padding: 12px 16px;
  background: var(--nav);
  border-bottom: 1px solid var(--border-hairline);
}
.m-data-table__skeleton-row {
  display: grid;
  grid-template-columns: 2fr 1fr 1fr 1fr;
  align-items: center;
  gap: 16px;
  padding: 15px 16px;
  border-bottom: 1px solid var(--border-hairline);
}
.m-data-table__skeleton-row:last-child {
  border-bottom: none;
}
.m-data-table__skeleton-stack {
  display: grid;
  gap: 7px;
}

.m-data-table__empty {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 10px;
  padding: 52px 16px;
  text-align: center;
  color: var(--text-secondary);
}
.m-data-table__empty p {
  margin: 0;
  font-size: 14px;
}
.m-data-table__empty-icon {
  width: 44px;
  height: 44px;
  border-radius: 12px;
  background: var(--bg-subtle);
  color: var(--text-muted);
  display: grid;
  place-items: center;
}
</style>
