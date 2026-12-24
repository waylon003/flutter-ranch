import type { InputHTMLAttributes } from 'vue'

export { default as MPageShell, type PageKpiItem } from './MPageShell.vue'
export { default as MDataTable, renderCellStack, renderNumCell, type CellStackOptions } from './MDataTable.vue'
export { default as MFormDrawer } from './MFormDrawer.vue'
export { default as MConfirmModal } from './MConfirmModal.vue'
export { default as MStatusTag, type StatusSemantic, type StatusDomain } from './MStatusTag.vue'
export { default as MPermBadge, type PermBadgeTone } from './MPermBadge.vue'

export function inputTestAttrs(testId: string, extra: InputHTMLAttributes = {}): InputHTMLAttributes {
  return { ...extra, 'data-testid': testId } as InputHTMLAttributes
}
