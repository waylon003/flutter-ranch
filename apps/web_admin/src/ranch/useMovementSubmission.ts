import { computed, ref } from 'vue'
import { ApiError } from '../session'
import type { Get } from './workspace'

interface MovementContext {
  flockId?: string | null
  eventType: string
  eventDate: string
  inWithholding?: boolean
  until?: string | null
}

export function useMovementSubmission(api: Get, context: () => MovementContext) {
  const confirmOpen = ref(false)
  const conflict = ref<{ flockId: string; until: string }>()
  let clientUuid: string

  function resetMovement() {
    clientUuid = crypto.randomUUID()
    conflict.value = undefined
    confirmOpen.value = false
  }

  const withholding = computed(() => {
    const { flockId, eventType, eventDate, inWithholding, until } = context()
    // 羊群列表仅返回当前有效期，历史补录以服务端冲突返回的截止日为准。
    const cutoff = conflict.value && conflict.value.flockId === flockId ? conflict.value.until : until
    const restricted = cutoff && eventDate ? eventDate <= cutoff : Boolean(inWithholding)
    return {
      until: cutoff,
      warn: eventType === 'SALE' && (inWithholding || restricted),
      restricted: eventType === 'SALE' && restricted,
    }
  })

  async function submitMovement(body: Record<string, unknown>, confirmed: boolean) {
    const { flockId } = context()
    if (!flockId) return false
    if (withholding.value.restricted && (!confirmed || !String(body.notes ?? '').trim())) {
      confirmOpen.value = true
      return false
    }
    try {
      await api(`/flocks/${flockId}/movements`, 'POST', {
        ...body,
        client_uuid: clientUuid,
        source_ref_type: 'MANUAL',
        ...(confirmed && withholding.value.restricted ? { confirm_withholding_override: true } : {}),
      })
    } catch (e) {
      if (!(e instanceof ApiError) || e.code !== 'FLOCK_IN_WITHHOLDING') throw e
      const until = e.details?.withholding_until
      if (typeof until === 'string') conflict.value = { flockId, until }
      confirmOpen.value = true
      return false
    }
    confirmOpen.value = false
    return true
  }

  return { withholding, confirmOpen, resetMovement, submitMovement }
}
