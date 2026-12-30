export interface CurrentWeather {
  temperature_c: number | null
  feels_like_c: number | null
  humidity_percent: number | null
  wind_speed_kph: number | null
  condition_code: string
  description: string
}

export interface ForecastDay {
  date: string
  high_c: number | null
  low_c: number | null
  precipitation_probability: number | null
  rain_mm: number | null
  rain_warning: boolean
}

export interface WeatherResponse {
  available: boolean
  reason?: string
  current?: CurrentWeather | null
  forecast?: ForecastDay[] | null
  fetched_at?: string | null
}

export interface MarketIndicator {
  code: string
  name: string
  species: string
  price_c_kg_cwt: number | null
  change_c_kg_cwt: number | null
  date?: string
}

export interface MarketResponse {
  available: boolean
  indicators: MarketIndicator[]
  source: string
  fetched_at?: string | null
}

const KNOWN_CONDITION_KEYS: Record<string, string> = {
  CLEAR: 'weatherCond_CLEAR',
  MOSTLY_CLEAR: 'weatherCond_MOSTLY_CLEAR',
  PARTLY_CLOUDY: 'weatherCond_PARTLY_CLOUDY',
  MOSTLY_CLOUDY: 'weatherCond_MOSTLY_CLOUDY',
  CLOUDY: 'weatherCond_CLOUDY',
  FOG: 'weatherCond_FOG',
  LIGHT_RAIN: 'weatherCond_LIGHT_RAIN',
  RAIN: 'weatherCond_RAIN',
  HEAVY_RAIN: 'weatherCond_HEAVY_RAIN',
  SHOWERS: 'weatherCond_SHOWERS',
  SCATTERED_SHOWERS: 'weatherCond_SHOWERS',
  THUNDERSTORM: 'weatherCond_THUNDERSTORM',
  WINDY: 'weatherCond_WINDY',
}

export function weatherConditionKey(code?: string | null): string | null {
  if (!code) return null
  return KNOWN_CONDITION_KEYS[code.trim().toUpperCase()] ?? null
}

export function weatherIconName(code?: string | null, hasRainWarning = false): string {
  const norm = (code ?? '').trim().toUpperCase()
  if (norm.includes('RAIN') || norm.includes('SHOWER') || norm.includes('STORM') || norm.includes('DRIZZLE')) {
    return 'rain'
  }
  if (norm.includes('CLOUD') || norm.includes('FOG') || norm.includes('OVERCAST')) {
    return hasRainWarning ? 'rain' : 'cloud'
  }
  if (norm.includes('WIND')) {
    return 'wind'
  }
  return 'sun'
}

export function formatForecastRain(day: ForecastDay, dryLabel: string) {
  const probability = day.precipitation_probability
  const amount = day.rain_mm
  const parts: string[] = []
  if (probability != null && Number.isFinite(probability)) parts.push(Math.round(probability) + '%')
  if (amount != null && Number.isFinite(amount)) parts.push(amount.toFixed(1) + ' mm')
  const dry = !day.rain_warning && parts.length > 0 && !probability && !amount
  return { dry, text: dry ? dryLabel : parts.join(' · ') || '—' }
}

export function formatTemp(val: number | null | undefined): string {
  if (val == null || !Number.isFinite(val)) return '—'
  return `${Math.round(val)}°C`
}

export function formatTempRange(low: number | null | undefined, high: number | null | undefined): string {
  if (low == null && high == null) return '—'
  const lo = low != null && Number.isFinite(low) ? `${Math.round(low)}°` : '—'
  const hi = high != null && Number.isFinite(high) ? `${Math.round(high)}°` : '—'
  return `${lo} / ${hi}`
}

export function formatMarketNumber(val: number | null | undefined, locale: string): string {
  if (val == null || !Number.isFinite(val)) return '—'
  return val.toLocaleString(locale, { minimumFractionDigits: 1, maximumFractionDigits: 1 })
}

export function formatMarketDelta(val: number | null | undefined, locale: string): string {
  if (val == null || !Number.isFinite(val)) return ''
  const abs = Math.abs(val).toLocaleString(locale, { minimumFractionDigits: 1, maximumFractionDigits: 1 })
  if (val > 0.04) return `+${abs}`
  if (val < -0.04) return `-${abs}`
  return '0.0'
}
