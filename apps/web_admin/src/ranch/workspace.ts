import { computed, inject, onScopeDispose, ref, shallowRef, type ComputedRef, type InjectionKey } from 'vue'
import { useI18n } from 'vue-i18n'
import {formatDate} from '../time'
import { ApiError, useSession } from '../session'

export type Role = 'owner' | 'admin' | 'operator' | 'viewer'
export type Status = 'active' | 'inactive'
export type ModuleLevel = 'none' | 'read' | 'operate' | 'admin'
export interface ModulePerms {
  iot: { level: ModuleLevel }
  asset: { level: ModuleLevel }
  task: { level: ModuleLevel; scope: 'all' | 'assigned_only' }
  finance: { level: ModuleLevel; sensitive: boolean }
}
export type Point = [number, number]
export interface Ranch {
  id: string; name: string; locality?: string; state_code?: string; time_zone: string
  address?: string; longitude: number | null; latitude: number | null
}
export interface Membership { ranch: Ranch; role: Role; effective_perms?: ModulePerms }
export interface Invitation { id: string; ranch_id: string; ranch_name: string; role: Role; expires_at: string }
export interface Device {
  id: string; name: string; device_sn: string; product_type: 'ai_camera' | 'wool_analyzer' | 'rfid_printer'
  zone_id: string | null; status: Status
}
export interface Zone {
  id: string; name: string; version: number
  boundary_geojson: { type: 'Polygon'; coordinates: [Point[]] } | null
  area_ha?: number | null; target_dse_per_ha?: number | null; land_use?: string; enterprise_id?: string | null
}
export interface Flock {
  id: string; name: string; number: string; breed: string; flock_type: string; zone_id: string | null
  quantity: number | null; total_dse?: number | null; tag_count?: number; test_count?: number; status: Status; health_status: string; version: number
  enterprise_id?: string | null; species?: string; livestock_class?: string
  dse_per_head?: number | null; book_value_per_head?: number | null; has_movements?: boolean
  in_withholding?: boolean; withholding_until?: string | null
}
export interface Enterprise {
  id: string; ranch_id: string; name: string
  category: 'SHEEP' | 'CATTLE' | 'CROP' | 'FODDER' | 'PASTURE' | 'OVERHEAD'
  unit_basis: 'HEAD' | 'DSE' | 'HA' | 'NONE'; is_active: boolean
  created_at: string; updated_at: string
}
export interface Page<T> { items: T[]; total?: number; next_cursor: string | null }
export type Get = <T>(path: string, method?: string, body?: unknown,signal?:AbortSignal) => Promise<T>
export const membershipKey: InjectionKey<ComputedRef<Membership | undefined>> = Symbol('membership')

export function useRanch() {
  const session = useSession()
  const { locale } = useI18n()
  // 页面按牧场、角色重新挂载。异步流程始终使用进入页面时的牧场，防止切换后写入另一牧场。
  const current = inject(membershipKey)?.value
  if (!current) throw new Error('No active ranch')
  const { ranch, role } = current
  const api: Get = (path, method, body,signal) => session.api('ranch', '/ranches/' + ranch.id + path, method, body,signal)
  const download = (path: string, signal?: AbortSignal, body?: unknown) => session.download('ranch', '/ranches/' + ranch.id + path, signal, body)
  const maintain = role === 'owner' || role === 'admin'
  const assetLevel = current.effective_perms?.asset?.level ?? ({ owner: 'admin', admin: 'admin', operator: 'operate', viewer: 'read' } as const)[role]
  const canReadAssets = ['read', 'operate', 'admin'].includes(assetLevel)
  const canOperateAssets = ['operate', 'admin'].includes(assetLevel)
  const canAdminAssets = assetLevel === 'admin'
  const financeLevel = current.effective_perms?.finance?.level ?? ({ owner: 'admin', admin: 'operate', operator: 'none', viewer: 'none' } as const)[role]
  const canReadFinance = ['read', 'operate', 'admin'].includes(financeLevel)
  const canOperateFinance = ['operate', 'admin'].includes(financeLevel)
  const canAdminFinance = financeLevel === 'admin'
  const canSeeFinanceSensitive = current.effective_perms?.finance?.sensitive ?? (role === 'owner')
  const taskLevel = current.effective_perms?.task?.level ?? ({ owner: 'admin', admin: 'admin', operator: 'operate', viewer: 'read' } as const)[role]
  const taskScope = current.effective_perms?.task?.scope ?? 'all'
  const canReadTasks = ['read', 'operate', 'admin'].includes(taskLevel)
  const canOperateTasks = ['operate', 'admin'].includes(taskLevel)
  const canAdminTasks = taskLevel === 'admin'
  const canCreateTasks = canAdminTasks && taskScope !== 'assigned_only'
  const date=(value:string|number|null)=>formatDate(value,ranch.time_zone,locale.value)
  return {
    ranch, role, api, download, maintain, effectivePerms: current.effective_perms,
    canReadAssets, canOperateAssets, canAdminAssets,
    canReadFinance, canOperateFinance, canAdminFinance, canSeeFinanceSensitive,
    canReadTasks, canOperateTasks, canAdminTasks, canCreateTasks,
    canImport: role !== 'viewer', date,
  }
}

export function errorKey(e: unknown) {
  if (!(e instanceof ApiError)) return 'loadError'
  const messages: Record<string, string> = {
    DEVICE_IN_USE: 'deviceInUse', DEVICE_CLAIM_CONFLICT: 'claimConflict',
    RESOURCE_IN_USE: 'inUse', VERSION_CONFLICT: 'conflict', RANCH_NOT_EMPTY: 'notEmpty',
    MEMBER_EXISTS: 'memberExists', INVITATION_EXPIRED: 'inviteExpired', INVITATION_INVALID: 'inviteInvalid', FORBIDDEN: 'denied',
    VALIDATION_FAILED: 'invalid', NOT_FOUND: 'notFound', CONFLICT: 'duplicate', RATE_LIMITED: 'limited',
    PHOTO_NOT_AVAILABLE: 'noPhoto', INVITATION_DELIVERY_UNAVAILABLE: 'inviteUnavailable',
    OBJECT_STORAGE_UNAVAILABLE: 'storageUnavailable', INVALID_PHOTO: 'photoInvalid',
    PHOTO_UPLOAD_FAILED: 'photoUploadFailed', PHOTO_UPLOAD_MISMATCH: 'photoUploadFailed', TASK_CANCELLED: 'taskCancelled',
    TASK_TEMPLATE_LIMIT: 'taskTemplateLimit',
    TEMPLATE_ALREADY_APPLIED: 'financeTemplateApplied', TRANSACTION_STATE_CONFLICT: 'financeTxStateConflict',
    HEADCOUNT_UNINITIALIZED: 'headcountUninitialized', INSUFFICIENT_HEADCOUNT: 'insufficientHeadcount',
    FLOCK_INACTIVE: 'flockInactive', INSUFFICIENT_STOCK: 'insufficientStock',
  }
  return messages[e.code] || (e.status === 403 ? 'denied' : 'loadError')
}

export function useAction(message: (error:unknown) => string = errorKey) {
  const busy = ref(false)
  const error = ref('')
  async function run(action: () => Promise<void>) {
    if (busy.value) return
    busy.value = true
    error.value = ''
    try { await action() }
    catch (e) { error.value = message(e) }
    finally { busy.value = false }
  }
  return { busy, error, run }
}

export function query(path: string, params: Record<string, string>) {
  const search = new URLSearchParams()
  for (const [key, value] of Object.entries(params)) if (value) search.set(key, value)
  return path + (search.size ? '?' + search : '')
}

export function usePage<T>(api: Get, size = 25) {
  const total = ref(0)
  const rows = shallowRef<T[]>([])
  const next = ref<string | null>(null)
  const cursors = ref<string[]>([''])
  const page = computed(() => cursors.value.length)
  const { busy,error,run }=useRead()
  let applied=''
  async function fetchPage(path:string,history:string[]):Promise<void>{
    const url = path + (path.includes('?') ? '&' : '?') + new URLSearchParams({
      limit: String(size), ...(history.at(-1) ? { cursor: history.at(-1)! } : {}),
    })
    await run(async signal=>{
      const result=await api<Page<T>>(url,'GET',undefined,signal)
      if(signal.aborted)return
      if(!result.items.length && history.length>1){await fetchPage(path,history.slice(0,-1));return}
      applied = path
      cursors.value = history
      total.value = result.total ?? result.items.length
      rows.value = result.items
      next.value = result.next_cursor
    })
  }
  const load = (path: string) => fetchPage(path, [''])
  const forward = () => next.value && fetchPage(applied, [...cursors.value, next.value])
  const back = () => page.value > 1 && fetchPage(applied, cursors.value.slice(0, -1))
  const refresh = () => applied && fetchPage(applied, cursors.value)
  return { total, rows, page, next, busy, error, load, forward, back, refresh }
}

export async function* pages<T>(api: Get, path: string) {
  let cursor: string | null = null
  do {
    const params = new URLSearchParams({ limit: '100' })
    if (cursor) params.set('cursor', cursor)
    const result: Page<T> = await api(path + (path.includes('?') ? '&' : '?') + params)
    yield result.items
    cursor = result.next_cursor
  } while (cursor)
}

export function byId(list: {id: string; name: string}[], id: string | null) {
  return id ? list.find(i => i.id === id)?.name ?? id.slice(0, 8) : '—'
}

export function useRead(){
 const busy=ref(false),error=ref('')
 let active:AbortController|undefined
 onScopeDispose(()=>active?.abort())
 async function run(read:(signal:AbortSignal)=>Promise<void>){
  active?.abort()
  const ctrl=active=new AbortController()
  busy.value=true;error.value=''
  try{await read(ctrl.signal)}
  catch(e){if(!ctrl.signal.aborted)error.value=errorKey(e)}
  finally{if(active===ctrl)busy.value=false}
 }
 return {busy,error,run}
}
