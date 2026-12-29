export type FinanceSection = 'INCOME' | 'DIRECT_COST' | 'LABOUR' | 'OVERHEAD'
export type FinanceTemplate = 'AU_LIVESTOCK_ONLY' | 'AU_MIXED_FARM'
export type CalcMode = 'FIXED' | 'DRIVER'
export type DriverType = 'PER_HEAD_TREATMENT' | 'PER_HA_INPUT' | 'LABOUR_HOURS' | 'PERCENT_OF_BASE'
export type TxDirection = 'IN' | 'OUT'
export type TxStatus = 'PENDING_REVIEW' | 'CONFIRMED' | 'VOID'
export type TxSourceType = 'MANUAL' | 'FARM_TASK' | 'LIVESTOCK_MOVEMENT' | 'CSV_IMPORT'

export const TAX_CODES = ['GST_10', 'GST_FREE', 'BAS_EXCLUDED'] as const
export type TaxCode = typeof TAX_CODES[number]

export interface ExportBatch {
  id: string
  format: 'GENERAL_CSV' | 'XERO_CSV' | 'BVA_CSV'
  row_count: number
  total_gross: number
  total_gst: number
  marked_exported: boolean
  reverted_at: string | null
  created_at: string
}

export function previewTax(amount: number, code: TaxCode, inclusive: boolean, override?: number) {
  const cents = Math.round(amount * 100)
  const gst = code !== 'GST_10' ? 0 : override === undefined
    ? Math.floor((cents + 5) / (inclusive ? 11 : 10))
    : Math.round(override * 100)
  const gross = inclusive ? cents : cents + gst
  return { net: (gross - gst) / 100, gst: gst / 100, gross: gross / 100 }
}

export function saveCsv({ blob, filename }: { blob: Blob; filename: string }) {
  const link = document.createElement('a')
  link.href = URL.createObjectURL(blob)
  link.download = filename
  link.click()
  setTimeout(() => URL.revokeObjectURL(link.href), 1000)
}

export interface FinanceAccount {
  default_tax_code: TaxCode
  id: string
  ranch_id: string
  parent_id: string | null
  account_code: string
  name: string
  section: FinanceSection
  default_is_cash: boolean
  sort_order: number
  is_active: boolean
  created_at: string
  updated_at: string
}

export interface BudgetPlan {
  id: string
  ranch_id: string
  name: string
  fiscal_year_start: string
  fiscal_year_end: string
  currency: string
  status: 'DRAFT' | 'ACTIVE' | 'ARCHIVED'
  created_at: string
  updated_at: string
}

export interface BudgetLine {
  id: string
  ranch_id: string
  plan_id: string
  enterprise_id: string
  account_id: string
  month_date: string
  calc_mode: CalcMode
  driver_type: DriverType | null
  driver_params: Record<string, number>
  budget_amount: number | string
  is_cash: boolean
  notes: string
  created_at?: string
  updated_at?: string
}

export interface FinanceTransaction {
  tax_code: TaxCode
  tax_inclusive: boolean
  gst_amount: number
  net_amount: number
  exported_at: string | null
  export_batch_id: string | null
  external_provider: string | null
  external_id: string | null
  external_synced_at: string | null
  id: string
  ranch_id: string
  client_uuid: string | null
  tx_date: string
  enterprise_id: string | null
  account_id: string | null
  direction: TxDirection
  quantity: number | string | null
  unit: string
  unit_price: number | string | null
  amount: number | string
  is_cash: boolean
  status: TxStatus
  source_type: TxSourceType
  source_id: string | null
  asset_type: string | null
  asset_id: string | null
  counterparty: string
  invoice_no: string
  receipt_photos: unknown[]
  description: string
  created_by: string
  reviewed_by: string | null
  reviewed_at: string | null
  created_at: string
  updated_at: string
}

export interface OperatingBvaMonth {
  month_date: string
  budget: Partial<Record<FinanceSection, number | string>>
  actual: Partial<Record<FinanceSection, number | string>>
  operating_net?: number | string
}

export interface OperatingBvaReport {
  tax_basis: 'EX_GST'
  budget: Partial<Record<FinanceSection, number | string>>
  actual: Partial<Record<FinanceSection, number | string>>
  months: OperatingBvaMonth[]
  excludes_stock_valuation: boolean
  operating_net?: number | string
}

export interface ReceiptSignature {
  object_key: string
  method: string
  expires_at: string
  signature: string
}

export const ALL_SECTIONS: readonly FinanceSection[] = ['INCOME', 'DIRECT_COST', 'LABOUR', 'OVERHEAD']
export const NON_SENSITIVE_SECTIONS: readonly FinanceSection[] = ['INCOME', 'DIRECT_COST', 'OVERHEAD']

export const DRIVER_TYPES: readonly DriverType[] = [
  'PER_HEAD_TREATMENT',
  'PER_HA_INPUT',
  'LABOUR_HOURS',
  'PERCENT_OF_BASE',
]

export interface DriverParamField {
  key: string
  required: boolean
  defaultValue?: number
  min: number
  max?: number
  step: number
}

export const DRIVER_PARAM_SPECS: Record<DriverType, readonly DriverParamField[]> = {
  PER_HEAD_TREATMENT: [
    { key: 'headcount', required: true, min: 0, step: 1 },
    { key: 'times', required: false, defaultValue: 1, min: 0, step: 0.5 },
    { key: 'ratio', required: false, defaultValue: 1, min: 0, max: 1, step: 0.01 },
    { key: 'unit_price', required: true, min: 0, step: 0.01 },
  ],
  PER_HA_INPUT: [
    { key: 'area_ha', required: true, min: 0, step: 0.1 },
    { key: 'rate_per_ha', required: true, min: 0, step: 0.0001 },
    { key: 'unit_price', required: true, min: 0, step: 0.01 },
    { key: 'freight_per_unit', required: false, defaultValue: 0, min: 0, step: 0.01 },
    { key: 'application_cost_per_ha', required: false, defaultValue: 0, min: 0, step: 0.01 },
  ],
  LABOUR_HOURS: [
    { key: 'hours', required: true, min: 0, step: 0.5 },
    { key: 'hourly_rate', required: true, min: 0, step: 0.01 },
    { key: 'on_cost_rate', required: false, defaultValue: 0.12, min: 0, max: 1, step: 0.01 },
  ],
  PERCENT_OF_BASE: [
    { key: 'base_amount', required: true, min: 0, step: 0.01 },
    { key: 'rate', required: true, min: 0, max: 1, step: 0.001 },
  ],
}

export function toNumber(value: number | string | null | undefined): number {
  if (value === null || value === undefined || value === '') return 0
  const n = typeof value === 'number' ? value : Number(value)
  return Number.isFinite(n) ? n : 0
}

export function roundHalfUp2(value: number): number {
  if (!Number.isFinite(value)) return 0
  const sign = value < 0 ? -1 : 1
  return (sign * Math.round((Math.abs(value) + Number.EPSILON) * 100)) / 100
}

export function formatMoney(value: number | string | null | undefined, currency = 'AUD', locale = 'en-AU'): string {
  const num = toNumber(value)
  try {
    return num.toLocaleString(locale, {
      style: 'currency',
      currency: currency || 'AUD',
      minimumFractionDigits: 2,
      maximumFractionDigits: 2,
    })
  } catch {
    return `${currency || 'AUD'} ${num.toFixed(2)}`
  }
}

export function formatSignedMoney(value: number, currency = 'AUD', locale = 'en-AU'): string {
  const formatted = formatMoney(Math.abs(value), currency, locale)
  if (value > 0.004) return `+${formatted}`
  if (value < -0.004) return `-${formatted}`
  return formatted
}

export function normalizeDate(raw: string | null | undefined): string {
  if (!raw) return ''
  return raw.slice(0, 10)
}

export function formatMonthLabel(raw: string): string {
  const iso = normalizeDate(raw)
  return iso.length >= 7 ? iso.slice(0, 7) : iso
}

export function buildPlanMonths(startDate: string, endDate: string): string[] {
  const s = normalizeDate(startDate)
  const e = normalizeDate(endDate)
  if (!/^\d{4}-\d{2}-\d{2}$/.test(s) || !/^\d{4}-\d{2}-\d{2}$/.test(e)) return []
  const [sy, sm] = s.split('-').map(Number)
  const [ey, em] = e.split('-').map(Number)
  const out: string[] = []
  let y = sy
  let m = sm
  while ((y < ey || (y === ey && m <= em)) && out.length < 36) {
    out.push(`${String(y).padStart(4, '0')}-${String(m).padStart(2, '0')}-01`)
    m++
    if (m > 12) {
      m = 1
      y++
    }
  }
  return out
}

export function defaultAuFiscalYear(): { start: string; end: string; name: string } {
  const now = new Date()
  const year = now.getMonth() >= 6 ? now.getFullYear() : now.getFullYear() - 1
  const next = year + 1
  return {
    start: `${year}-07-01`,
    end: `${next}-06-30`,
    name: `FY${year}-${String(next).slice(-2)} Operating Budget`,
  }
}

export function defaultDriverParams(driver: DriverType): Record<string, number | null> {
  const params: Record<string, number | null> = {}
  for (const field of DRIVER_PARAM_SPECS[driver]) {
    params[field.key] = field.defaultValue ?? null
  }
  return params
}

export function previewDriverAmount(
  driver: DriverType,
  raw: Record<string, number | null | undefined>,
): number | null {
  const specs = DRIVER_PARAM_SPECS[driver]
  const vals: Record<string, number> = {}
  for (const field of specs) {
    const v = raw[field.key]
    if (v === null || v === undefined || !Number.isFinite(v)) {
      if (field.required) return null
      vals[field.key] = field.defaultValue ?? 0
    } else {
      if (v < field.min) return null
      if (field.max !== undefined && v > field.max) return null
      vals[field.key] = v
    }
  }
  let result = 0
  if (driver === 'PER_HEAD_TREATMENT') {
    result = vals.headcount * vals.times * vals.ratio * vals.unit_price
  } else if (driver === 'PER_HA_INPUT') {
    result = vals.area_ha * (vals.rate_per_ha * (vals.unit_price + vals.freight_per_unit) + vals.application_cost_per_ha)
  } else if (driver === 'LABOUR_HOURS') {
    result = vals.hours * vals.hourly_rate * (1 + vals.on_cost_rate)
  } else if (driver === 'PERCENT_OF_BASE') {
    result = vals.base_amount * vals.rate
  }
  return roundHalfUp2(result)
}

export function cleanDriverParams(
  driver: DriverType,
  raw: Record<string, number | null | undefined>,
): Record<string, number> {
  const out: Record<string, number> = {}
  for (const field of DRIVER_PARAM_SPECS[driver]) {
    const v = raw[field.key]
    if (v !== null && v !== undefined && Number.isFinite(v)) {
      out[field.key] = v
    } else if (field.defaultValue !== undefined) {
      out[field.key] = field.defaultValue
    }
  }
  return out
}

export function spreadAmountAcrossMonths(total: number, months: string[]): number[] {
  if (!months.length) return []
  const totalCents = Math.round(total * 100)
  const baseCents = Math.floor(totalCents / months.length)
  const remainder = totalCents - baseCents * months.length
  return months.map((_, index) => (baseCents + (index === months.length - 1 ? remainder : 0)) / 100)
}

export function sectionVariance(section: FinanceSection, budget: number, actual: number): number {
  return section === 'INCOME' ? roundHalfUp2(actual - budget) : roundHalfUp2(budget - actual)
}
