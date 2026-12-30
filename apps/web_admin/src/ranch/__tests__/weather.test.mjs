import assert from 'node:assert/strict'
import test from 'node:test'
import { forecastIsoDate, formatForecastDate, todayIso } from '../date.ts'
import { formatForecastRain, formatTempRange } from '../externalData.ts'
import { ranchZh, ranchEn } from '../translations.ts'

test('UTC 时间按牧场时区跨年，纯日期保持当地日历日', () => {
  const instant = '2026-12-31T12:30:00Z'
  assert.equal(todayIso('Pacific/Auckland', new Date(instant)), '2027-01-01')
  assert.equal(forecastIsoDate(instant, 'Australia/Sydney'), '2026-12-31')
  assert.equal(forecastIsoDate(instant, 'Pacific/Auckland'), '2027-01-01')
  assert.equal(forecastIsoDate('2026-12-31', 'Pacific/Auckland'), '2026-12-31')
  assert.equal(forecastIsoDate('invalid', 'Australia/Sydney'), '')
})

test('中英文相对日期、跨年明天和星期格式', () => {
  const format = (iso, today) => [
    formatForecastDate(iso, today, 'zh-CN', key => ranchZh[key]),
    formatForecastDate(iso, today, 'en-AU', key => ranchEn[key]),
  ]
  assert.deepEqual(format('2026-12-31', '2026-12-31'), ['今天', 'Today'])
  assert.deepEqual(format('2027-01-01', '2026-12-31'), ['明天', 'Tomorrow'])
  assert.deepEqual(format('2026-12-31', '2026-12-29'), ['周四 12/31', 'Thu 31/12'])
  assert.deepEqual(format('', '2026-12-31'), ['—', '—'])
})

test('无雨、预警、单项及缺失预报不会混淆', () => {
  const rain = (precipitation_probability, rain_mm, rain_warning = false) =>
    formatForecastRain({ precipitation_probability, rain_mm, rain_warning }, ranchZh.weatherDry)
  assert.deepEqual(rain(0, 0), { dry: true, text: '无雨' })
  assert.deepEqual(rain(72.6, 5.25, true), { dry: false, text: '73% · 5.3 mm' })
  assert.equal(rain(60, 0, true).dry, false)
  assert.equal(rain(0, 0, true).dry, false)
  assert.equal(rain(null, 1).text, '1.0 mm')
  assert.equal(rain(40, null).text, '40%')
  assert.deepEqual(rain(null, null), { dry: false, text: '—' })
  assert.equal(formatTempRange(9.1, 15.7), '9° / 16°')
  assert.equal(formatTempRange(-3, null), '-3° / —')
})
