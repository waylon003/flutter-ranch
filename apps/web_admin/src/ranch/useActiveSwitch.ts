import { h, reactive } from 'vue'
import { NSwitch, useMessage } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { errorKey, useRanch } from './workspace'

export function useActiveSwitch<T extends { id: string; is_active: boolean; name: string }>(
  path: string, prefix: string, saved: (row: T) => void,
) {
  const { api } = useRanch()
  const { t } = useI18n()
  const message = useMessage()
  const pending = reactive(new Map<string, boolean>())

  async function toggle(id: string, active: boolean) {
    if (pending.has(id)) return
    pending.set(id, active)
    try {
      saved(await api<T>(path + '/' + id, 'PATCH', { is_active: active }))
    } catch (error) {
      message.error(t(errorKey(error)))
    } finally {
      // 仅在请求期间显示待提交值，失败后恢复原记录。
      pending.delete(id)
    }
  }

  return (row: T) => h(NSwitch, {
    'data-testid': prefix + '-active-' + row.id,
    'aria-label': row.name + ' · ' + t('active'),
    value: pending.get(row.id) ?? row.is_active,
    loading: pending.has(row.id),
    onUpdateValue: (value: boolean) => toggle(row.id, value),
  })
}
