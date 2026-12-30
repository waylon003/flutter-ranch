import { onScopeDispose, ref } from 'vue'
import { todayIso } from './date'

// 长时间打开的地图和任务中心也要跟随牧场跨日。
export function useRanchToday(timeZone: string) {
  const today = ref(todayIso(timeZone))
  const update = () => { today.value = todayIso(timeZone) }
  const timer = window.setInterval(update, 60_000)
  document.addEventListener('visibilitychange', update)
  onScopeDispose(() => {
    window.clearInterval(timer)
    document.removeEventListener('visibilitychange', update)
  })
  return today
}
