import { importLibrary, setOptions } from '@googlemaps/js-api-loader'

const key = import.meta.env.VITE_GOOGLE_MAPS_API_KEY?.trim()
export const configured = !!key
let started = false
let rejected = false
const listeners = new Set<() => void>()
export function observeFailure(callback: () => void) {
  listeners.add(callback)
  return () => listeners.delete(callback)
}
export async function loadMaps() {
  if (!key || rejected) throw new Error('Maps unavailable')
  if (!started) {
    started = true
    const win = window as Window & { gm_authFailure?: () => void }
    win.gm_authFailure = () => {
      rejected = true
      for (const notify of listeners) notify()
    }
    setOptions({ key, v: 'weekly', region: 'AU', language: document.documentElement.lang === 'zh-CN' ? 'zh-CN' : 'en', authReferrerPolicy: 'origin' })
  }
  return importLibrary('maps')
}

export async function geocode(address:string):Promise<[number,number]>{
 await loadMaps()
 const {Geocoder}=await importLibrary('geocoding')
 const {results}=await new Geocoder().geocode({address,region:'AU'})
 const p=results[0].geometry.location
 return [p.lng(),p.lat()]
}
