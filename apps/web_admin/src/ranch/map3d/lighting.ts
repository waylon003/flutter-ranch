import { Color, MathUtils } from 'three'

export type LightingMode = 'day' | 'dusk' | 'night'
export type LightingSelection = 'auto' | LightingMode

export function ranchClock(timeZone: string, now = new Date()) {
  const options = { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' } as const
  let local = !timeZone
  let time: string
  try {
    time = new Intl.DateTimeFormat('en-GB', { ...options, timeZone }).format(now)
  } catch {
    local = true
    time = new Intl.DateTimeFormat('en-GB', options).format(now)
  }
  // 固定为 24 小时制 HH:mm，边界分钟归入新时段。
  const mode: LightingMode = time < '06:00' || time >= '19:30' ? 'night' : time < '17:30' ? 'day' : 'dusk'
  return { time, mode, local }
}

export const lightingPresets = {
  day: {
    zenith: new Color('#589fe2'), horizon: new Color('#daeaff'), density: 0.078,
    sun: new Color('#fff6e5'), power: 2.5, elevation: 1.2,
    sky: new Color('#d2eaff'), ground: new Color('#bd9d71'), fill: 1.54,
    night: 0, bulbs: 0, yard: 0, exposure: 1.05,
  },
  dusk: {
    zenith: new Color('#76628c'), horizon: new Color('#f5ac76'), density: 0.1,
    sun: new Color('#ff9d49'), power: 3.2, elevation: 0.36,
    sky: new Color('#ffd4bc'), ground: new Color('#bd9d71'), fill: 1.03,
    night: 0, bulbs: 1, yard: 0.42, exposure: 1.12,
  },
  night: {
    zenith: new Color('#050d24'), horizon: new Color('#1c3152'), density: 0.065,
    sun: new Color('#c8dcff'), power: 1.68, elevation: 1.24,
    sky: new Color('#84a8e6'), ground: new Color('#4a5970'), fill: 1.02,
    night: 1, bulbs: 1, yard: 1, exposure: 0.95,
  },
}
export type Lighting = (typeof lightingPresets)[LightingMode]

const colors = ['zenith', 'horizon', 'sun', 'sky', 'ground'] as const
const scalars = ['density', 'power', 'elevation', 'fill', 'night', 'bulbs', 'yard', 'exposure'] as const

// 每次切档从上一帧出发，单次过渡复用同一份输出，不改写起点或预设。
export function transitionLighting(from: Lighting, to: Lighting, start: number) {
  const frame = { ...from }
  for (const key of colors) frame[key] = from[key].clone()
  return (now: number) => {
    const t = MathUtils.smoothstep(now - start, 0, 700)
    if (t === 1) return to
    for (const key of colors) frame[key].lerpColors(from[key], to[key], t)
    for (const key of scalars) frame[key] = MathUtils.lerp(from[key], to[key], t)
    return frame
  }
}
