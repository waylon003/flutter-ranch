import { ApiError } from '../session'
import { uploadMedia } from './media'
import type { Get } from './workspace'

export const photoTypes = ['image/jpeg', 'image/png', 'image/webp']
export function validPhoto(file: File) {
  return photoTypes.includes(file.type) && file.size > 0 && file.size <= 20 * 1024 * 1024
}

export function photoKeys(values: unknown[] = []): string[] {
  return values.map(item => {
    if (typeof item === 'string') return item
    const record = item as Record<string, unknown> | null
    const key = record?.object_key ?? record?.preview_url ?? record?.url
    return typeof key === 'string' ? key : ''
  }).filter(Boolean)
}

type Module = 'fixed-assets' | 'tasks' | 'finance'
interface Signature { download_url: string; expires_at: string }
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i

// 实例与当前页面的牧场和权限生命周期一致，不跨账号缓存私有 URL。
export function createPhotoStore(api: Get, module: Module, ranchId: string) {
  const cache = new Map<string, Promise<Signature>>()
  const finance = module === 'finance'

  function photoId(id: string, key: string) {
    const prefix = 'verified/' + module + '/' + (finance ? ranchId : id) + '/'
    const part = key.startsWith(prefix) ? key.slice(prefix.length) : ''
    return uuid.test(part) ? part : ''
  }

  async function resolve(id: string, key: string) {
    if (/^(https?:\/\/|\/(?!\/)|data:image\/)/i.test(key)) return key
    const photo = photoId(id, key)
    if (!photo || !id) return ''
    const path = finance
      ? '/finance/transactions/' + id + '/receipts/' + photo + '/download'
      : '/' + module + '/' + id + '/photos/' + photo + '/download'
    const previous = cache.get(path)
    if (previous) {
      const link = await previous
      if (Date.parse(link.expires_at) > Date.now() + 30000) return link.download_url
      if (cache.get(path) === previous) cache.delete(path)
    }
    const next = cache.get(path) ?? api<Signature>(path)
    cache.set(path, next)
    try {
      return (await next).download_url
    } catch (error) {
      cache.delete(path)
      throw error
    }
  }

  async function upload(id: string, file: File) {
    if (!validPhoto(file)) throw new ApiError(400, 'INVALID_PHOTO')
    const base = finance ? '/finance/receipts' : '/' + module + '/' + id + '/photo-uploads'
    try {
      const result = await uploadMedia<{ object_key: string }>(
        file,
        metadata => api(base + (finance ? '/sign-upload' : ''), 'POST', { ...metadata, content_type: file.type }),
        (uploadId, completion_token) => api(base + '/' + uploadId + '/complete', 'POST', { completion_token }),
      )
      if (!photoId(id, result.object_key)) throw new Error('Invalid object key')
      return result.object_key
    } catch (error) {
      if (error instanceof ApiError) throw error
      throw new ApiError(0, 'PHOTO_UPLOAD_FAILED')
    }
  }

  return { resolve, upload, photoId }
}

export type PhotoStore = ReturnType<typeof createPhotoStore>
