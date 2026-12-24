import { defineStore } from 'pinia'
import { ref } from 'vue'

export type Scope = 'ranch' | 'admin'
export interface Credentials {
  access_token: string
  refresh_token: string
}
export class ApiError extends Error {
  constructor(readonly status: number, readonly code: string) {
    super(code)
  }
}

const prefix = { ranch: '/api/v1', admin: '/api/admin/v1' }
const key = (scope: Scope) => 'moxton.' + scope + '.session'
export const loginPath = (scope: Scope) => scope === 'admin' ? '/admin/login' : '/login'
export const homePath = (scope: Scope) => scope === 'admin' ? '/admin/device-registry' : '/ranch/overview'

function read(scope: Scope): Credentials | null {
  try {
    const data = JSON.parse(sessionStorage.getItem(key(scope)) ?? 'null')
    if (data?.access_token && data?.refresh_token) return data
  } catch { sessionStorage.removeItem(key(scope)) }
  return null
}

async function request<T>(scope: Scope, path: string, method: string, body?: unknown, token?: string,signal?:AbortSignal): Promise<T> {
  const headers = new Headers()
  if (token) headers.set('Authorization', 'Bearer ' + token)
  if (body) headers.set('Content-Type', 'application/json')
  const apiPrefix = scope === 'ranch' && path.startsWith('/api/v2/') ? '' : prefix[scope]
  const response = await fetch(apiPrefix + path, {
    signal,method, headers, body: JSON.stringify(body), credentials: 'omit', redirect: 'error',
  })
  if (response.status === 204) return undefined as T
  // 设备上报的 int64 标识可能超过 JS 安全整数范围。
  const data = JSON.parse(await response.text(), (name, value, context?: {source?:string}) => {
    if (typeof value === 'number' && !Number.isSafeInteger(value)
      && ['batch_id', 'source_batch_id', 'session_id', 'source_video_id'].includes(name)) return context?.source ?? String(value)
    return value
  })
  if (!response.ok) throw new ApiError(response.status, data.code)
  return data
}

async function requestBlob(scope: Scope, path: string, token?: string, signal?: AbortSignal): Promise<{ blob: Blob; filename: string }> {
  const headers = new Headers()
  if (token) headers.set('Authorization', 'Bearer ' + token)
  const apiPrefix = scope === 'ranch' && path.startsWith('/api/v2/') ? '' : prefix[scope]
  const response = await fetch(apiPrefix + path, {
    signal, method: 'GET', headers, credentials: 'omit', redirect: 'error',
  })
  if (!response.ok) {
    let code = 'LOAD_ERROR'
    try {
      const parsed = JSON.parse(await response.text())
      if (parsed && typeof parsed.code === 'string') code = parsed.code
    } catch {
      // Non-JSON error response
    }
    throw new ApiError(response.status, code)
  }
  const disposition = response.headers.get('Content-Disposition') ?? ''
  const match = disposition.match(/filename\*?=(?:UTF-8''|")?([^";]+)/i)
  const filename = match ? decodeURIComponent(match[1].replace(/"/g, '').trim()) : 'export.csv'
  return { blob: await response.blob(), filename }
}

export function publicApi<T>(scope: Scope, path: string, body?: unknown, signal?:AbortSignal) {
  return request<T>(scope, path, body ? 'POST' : 'GET', body,undefined,signal)
}

export const useSession = defineStore('sessions', () => {
  const sessions = ref({ ranch: read('ranch'), admin: read('admin') })
  const refreshing: Partial<Record<Scope, Promise<void>>> = {}

  function save(scope: Scope, data: Credentials | null) {
    const value = data && { access_token: data.access_token, refresh_token: data.refresh_token }
    sessions.value[scope] = value
    if (value) sessionStorage.setItem(key(scope), JSON.stringify(value))
    else sessionStorage.removeItem(key(scope))
  }

  async function refresh(scope: Scope, old: Credentials) {
    try {
      const data = await publicApi<Credentials>(scope, '/auth/sessions/refresh', { refresh_token: old.refresh_token })
      if (sessions.value[scope] === old) save(scope, data)
    } catch (error) {
      if (error instanceof ApiError && error.status === 401 && sessions.value[scope] === old) {
        save(scope, null)
        if (location.pathname.startsWith('/' + scope + '/')) location.replace(loginPath(scope))
      }
      throw error
    } finally {
      delete refreshing[scope]
    }
  }

  async function api<T>(scope: Scope, path: string, method = 'GET', body?: unknown,signal?:AbortSignal): Promise<T> {
    const current = sessions.value[scope]
    if (!current) throw new ApiError(401, 'UNAUTHORIZED')
    try {
      return await request<T>(scope, path, method, body, current.access_token,signal)
    } catch (error) {
      if (!(error instanceof ApiError) || error.status !== 401) throw error
      if (sessions.value[scope] === current) {
        refreshing[scope] ??= refresh(scope, current)
        await refreshing[scope]
      }
      const next = sessions.value[scope]
      if (!next) throw error
      return request<T>(scope, path, method, body, next.access_token,signal)
    }
  }

  async function download(scope: Scope, path: string, signal?: AbortSignal): Promise<{ blob: Blob; filename: string }> {
    const current = sessions.value[scope]
    if (!current) throw new ApiError(401, 'UNAUTHORIZED')
    try {
      return await requestBlob(scope, path, current.access_token, signal)
    } catch (error) {
      if (!(error instanceof ApiError) || error.status !== 401) throw error
      if (sessions.value[scope] === current) {
        refreshing[scope] ??= refresh(scope, current)
        await refreshing[scope]
      }
      const next = sessions.value[scope]
      if (!next) throw error
      return requestBlob(scope, path, next.access_token, signal)
    }
  }

  async function logout(scope: Scope) {
    try {
      await api(scope, '/auth/sessions/current', 'DELETE')
    } finally {
      save(scope, null)
    }
  }

  return { sessions, save, api, download, logout }
})
