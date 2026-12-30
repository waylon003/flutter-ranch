const ISO_DATE_RE = /^\d{4}-\d{2}-\d{2}$/

export function normalizeIsoDate(raw: string | null | undefined): string {
  if (!raw) return ''
  const head = raw.trim().slice(0, 10)
  return ISO_DATE_RE.test(head) ? head : ''
}

export function isEnAuLocale(locale: string): boolean {
  return locale === 'en-AU' || locale.toLowerCase().startsWith('en')
}

export function datePickerFormat(locale: string): string {
  return isEnAuLocale(locale) ? 'dd/MM/yyyy' : 'yyyy-MM-dd'
}

export function formatDisplayDate(raw: string | null | undefined, locale: string): string {
  const iso = normalizeIsoDate(raw)
  if (!iso) return '—'
  const [y, m, d] = iso.split('-')
  return isEnAuLocale(locale) ? `${d}/${m}/${y}` : `${y}-${m}-${d}`
}

export function formatDisplayDateRange(from: string | null | undefined, to: string | null | undefined, locale: string): string {
  const start = formatDisplayDate(from, locale)
  const end = formatDisplayDate(to, locale)
  if (start === '—' && end === '—') return '—'
  return `${start} – ${end}`
}

export function toIsoDate(date: Date): string {
  const y = String(date.getFullYear()).padStart(4, '0')
  const m = String(date.getMonth() + 1).padStart(2, '0')
  const d = String(date.getDate()).padStart(2, '0')
  return `${y}-${m}-${d}`
}

export function todayIso(timeZone?: string, now = new Date()): string {
  if (timeZone) {
    try {
      const parts = new Intl.DateTimeFormat('en-CA', {
        timeZone,
        year: 'numeric',
        month: '2-digit',
        day: '2-digit',
      }).formatToParts(now)
      const map = Object.fromEntries(parts.map(p => [p.type, p.value]))
      if (map.year && map.month && map.day) return `${map.year}-${map.month}-${map.day}`
    } catch {
      // Fallback to local date if timeZone is invalid
    }
  }
  return toIsoDate(now)
}

export function forecastIsoDate(raw: string, timeZone: string): string {
  const iso = normalizeIsoDate(raw)
  if (!iso || !/T.*(?:Z|[+-]\d\d:\d\d)$/i.test(raw)) return iso
  // 天气接口的 interval.startTime 可能是前一天的 UTC 时间。
  const instant = new Date(raw)
  return Number.isFinite(instant.getTime()) ? todayIso(timeZone, instant) : ''
}

export function formatForecastDate(iso: string, today: string, locale: string, t: (key: string) => string): string {
  if (!iso) return '—'
  if (iso === today) return t('day0')
  if (iso === addDaysIso(today, 1)) return t('weatherTomorrow')
  const [, month, day] = iso.split('-')
  const weekday = t('calendarWeekday_' + weekdayIndexMon0(iso))
  return weekday + ' ' + (isEnAuLocale(locale) ? day + '/' + month : month + '/' + day)
}

export function parseIsoDate(iso: string): Date {
  const normalized = normalizeIsoDate(iso) || todayIso()
  const [y, m, d] = normalized.split('-').map(Number)
  return new Date(y, m - 1, d, 12, 0, 0, 0)
}

export function addDaysIso(iso: string, delta: number): string {
  const d = parseIsoDate(iso)
  d.setDate(d.getDate() + delta)
  return toIsoDate(d)
}

export function addMonthsIso(iso: string, delta: number): string {
  const d = parseIsoDate(iso)
  const day = d.getDate()
  d.setDate(1)
  d.setMonth(d.getMonth() + delta)
  const maxDay = new Date(d.getFullYear(), d.getMonth() + 1, 0, 12, 0, 0, 0).getDate()
  d.setDate(Math.min(day, maxDay))
  return toIsoDate(d)
}

/** Monday = 0, Tuesday = 1, ..., Sunday = 6 */
export function weekdayIndexMon0(iso: string): number {
  const day = parseIsoDate(iso).getDay()
  return (day + 6) % 7
}

export function startOfWeekIso(iso: string): string {
  return addDaysIso(iso, -weekdayIndexMon0(iso))
}

export function endOfWeekIso(iso: string): string {
  return addDaysIso(startOfWeekIso(iso), 6)
}

export function startOfMonthIso(iso: string): string {
  const d = parseIsoDate(iso)
  return toIsoDate(new Date(d.getFullYear(), d.getMonth(), 1, 12, 0, 0, 0))
}

export function endOfMonthIso(iso: string): string {
  const d = parseIsoDate(iso)
  return toIsoDate(new Date(d.getFullYear(), d.getMonth() + 1, 0, 12, 0, 0, 0))
}

export interface CalendarDayCell {
  iso: string
  day: number
  weekdayIndex: number
  inMonth: boolean
  isToday: boolean
}

export function buildMonthGrid(anchorIso: string, today = todayIso()): {
  from: string
  to: string
  days: CalendarDayCell[]
} {
  const monthStart = startOfMonthIso(anchorIso)
  const monthEnd = endOfMonthIso(anchorIso)
  const monthPrefix = monthStart.slice(0, 7)
  const from = startOfWeekIso(monthStart)
  const to = endOfWeekIso(monthEnd)
  const days: CalendarDayCell[] = []
  let cursor = from
  while (cursor <= to && days.length < 42) {
    days.push({
      iso: cursor,
      day: Number(cursor.slice(8, 10)),
      weekdayIndex: weekdayIndexMon0(cursor),
      inMonth: cursor.slice(0, 7) === monthPrefix,
      isToday: cursor === today,
    })
    cursor = addDaysIso(cursor, 1)
  }
  return { from, to, days }
}

export function buildWeekGrid(anchorIso: string, today = todayIso()): {
  from: string
  to: string
  days: CalendarDayCell[]
} {
  const from = startOfWeekIso(anchorIso)
  const to = addDaysIso(from, 6)
  const days: CalendarDayCell[] = []
  for (let i = 0; i < 7; i++) {
    const iso = addDaysIso(from, i)
    days.push({
      iso,
      day: Number(iso.slice(8, 10)),
      weekdayIndex: i,
      inMonth: true,
      isToday: iso === today,
    })
  }
  return { from, to, days }
}

export function formatMonthHeading(anchorIso: string, locale: string): string {
  const d = parseIsoDate(anchorIso)
  return new Intl.DateTimeFormat(isEnAuLocale(locale) ? 'en-AU' : 'zh-CN', {
    month: 'long', year: 'numeric',
  }).format(d)
}

export function auFiscalYearRange(refIso = todayIso()): { from: string; to: string; label: string } {
  const d = parseIsoDate(refIso)
  const startYear = d.getMonth() >= 6 ? d.getFullYear() : d.getFullYear() - 1
  const endYear = startYear + 1
  return {
    from: `${startYear}-07-01`,
    to: `${endYear}-06-30`,
    label: `FY${startYear}-${String(endYear).slice(-2)}`,
  }
}

export function currentQuarterRange(refIso = todayIso()): { from: string; to: string } {
  const d = parseIsoDate(refIso)
  const qStartMonth = Math.floor(d.getMonth() / 3) * 3
  const start = new Date(d.getFullYear(), qStartMonth, 1, 12, 0, 0, 0)
  const end = new Date(d.getFullYear(), qStartMonth + 3, 0, 12, 0, 0, 0)
  return { from: toIsoDate(start), to: toIsoDate(end) }
}

export function currentMonthRange(refIso = todayIso()): { from: string; to: string } {
  return {
    from: startOfMonthIso(refIso),
    to: endOfMonthIso(refIso),
  }
}

export function endOfTodayTimestamp(): number {
  const now = new Date()
  return new Date(now.getFullYear(), now.getMonth(), now.getDate(), 23, 59, 59, 999).getTime()
}
