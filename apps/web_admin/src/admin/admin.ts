import { inject, onMounted, ref, shallowRef, type InjectionKey } from 'vue'
import { useI18n } from 'vue-i18n'
import { ApiError, useSession } from '../session'
import { errorKey, query, useRead,useAction, type Get } from '../ranch/workspace'

export function useOperation() {
  return useAction(error => {
    const codes: Record<string,string> = {
      CONFLICT:'adminConflict', LAST_SUPER_ADMIN:'adminLastSuper', LEGAL_TRANSLATION_MISSING:'adminIncomplete',
      LEGAL_VERSION_EXISTS:'adminVersionExists', APP_VERSION_UNAVAILABLE:'adminVersionError',
      APK_UPLOAD_MISMATCH:'adminApkError',
    }
    return error instanceof ApiError && codes[error.code] || errorKey(error)
  })
}

export const roles = ['super_admin','ops_admin','factory_operator','support_viewer'] as const
export type StaffRole = typeof roles[number]
export interface Staff {
  id: string; email: string; display_name: string; role: StaffRole; status: 'active'|'disabled'
  permissions: string[]; created_at: string; last_login_at: string|null
}
export interface Listing<T> { items: T[]; total: number; page: number; page_size: number }
export const staffKey: InjectionKey<() => Staff> = Symbol('staff')

export function adminApi(): Get {
  const session = useSession()
  return (path,method,body,signal) => session.api('admin',path,method,body,signal)
}
export function useAdmin() {
  const { locale, t } = useI18n()
  const languageName = (code: string) => code === 'zh-CN' ? t('zhDoc') : code === 'en-AU' ? t('enDoc') : code
  const staff = inject(staffKey)!
  const can = (op: string) => staff().permissions.includes(op)
  const date = (value?: string|number|null) => value ? new Date(value).toLocaleString(locale.value, {dateStyle:'medium',timeStyle:'short'}) : '—'
  return { staff, can, date, languageName, api: adminApi() }
}
export function useList<T>(path: string, filters: () => Record<string,string> = () => ({}), size = 20, auto = true) {
  const api = adminApi()
  const { busy, run, error } = useRead()
  const list = shallowRef<Listing<T>>({items:[],page:1,page_size:size,total:0})
  const notice = ref('')
  let applied: Record<string,string> = {}
  function load(page: number, params: Record<string,string>):Promise<void> {
    return run(async signal => {
      const result = await api<Listing<T>>(query(path,{ ...params,page:String(page),page_size:String(size) }),'GET',undefined,signal)
      if(signal.aborted)return
      if(!result.items.length&&page>1){await load(Math.max(1,Math.ceil(result.total/size)),params);return}
      applied = params
      list.value = result
    })
  }
  const search = () => { notice.value = ''; return load(1,filters()) }
  const change = (page = list.value.page) => load(page,applied)
  if (auto) onMounted(search)
  return { list, busy, error, notice, search, change }
}
export const idHint = (id?:string|null) => id ? id.slice(0,8) : '—'
export const products = ['wool_analyzer','ai_camera','rfid_printer'] as const
export const registryStates = ['factory','active','revoked'] as const
export type Binding = {device_id:string; device_sn:string; ranch_name:string}
