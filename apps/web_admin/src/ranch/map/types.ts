import type { Device, Enterprise, Flock, Point, Zone } from '../workspace'

export type MapColorMode = 'zone' | 'enterprise' | 'land_use' | 'stocking'

export interface MapSummaryFlock {
  id: string
  name: string
  species?: string
  breed?: string
  quantity: number | null
  dse_per_head: number | null
  in_withholding?: boolean
  withholding_until?: string | null
}

export interface MapSummaryZone {
  id: string
  name: string
  area_ha: number | null
  target_dse_per_ha: number | null
  last_grazed_at: string | null
  zone_withholding_until: string | null
  total_head: number
  total_dse: number
  dse_per_ha: number | null
  flocks: MapSummaryFlock[]
}

export interface MapSummaryDevice {
  id: string
  name: string
  product_type: 'ai_camera' | 'wool_analyzer' | 'rfid_printer'
  status: 'active' | 'inactive'
  zone_id: string | null
  online: boolean
}

export interface MapSummaryTransfer {
  id: string
  from_zone_id: string | null
  to_zone_id: string
  flock_id: string
  flock_name: string
  headcount_delta: number
  source_ref_type: 'MANUAL' | 'CAMERA_SESSION' | 'FARM_TASK' | string
  source_ref_id: string | null
  source_ref_key: string | null
  event_date: string
  created_at: string
}

export const pinStyles = {
  GATE: { color: '#b46a1a', symbol: '⊞' },
  WATER: { color: '#087dc1', symbol: '≈' },
  HAZARD: { color: '#c23829', symbol: '!' },
  EXCLUSION: { color: '#7945b9', symbol: '⊘' },
} as const

export interface MapPin {
  id: string
  zone_id: string | null
  name: string
  pin_type: keyof typeof pinStyles
  notes: string
  lat: number
  lng: number
  status: 'ACTIVE' | 'RESOLVED'
}

export interface PendingMove {
  id: string
  title: string
  flock_id: string
  to_zone_id: string
  assignee_user_id: string | null
  planned_date: string | null
  status: 'TODO' | 'IN_PROGRESS'
}

export interface ZoneMapSummary {
  pins: MapPin[]
  pending_transfer_tasks: PendingMove[]
  zones: MapSummaryZone[]
  devices: MapSummaryDevice[]
  recent_transfers: MapSummaryTransfer[]
}

export interface MapFilters {
  enterpriseId: string
  landUse: string
  hasFlocksOnly: boolean
  hasDevicesOnly: boolean
  hasTasksOnly: boolean
  showTransfers: boolean
}

export interface MapFixedAsset {
  id: string
  name: string
  identifier: string
  asset_group: string
  status: string
  zone_id: string | null
}

export interface ZoneTaskCounts {
  openTaskCount: number
  overdueTaskCount: number
  inProgressTaskCount: number
}

export interface ZoneOverlayData extends ZoneTaskCounts {
  zoneId: string
  name: string
  areaHa: number | null
  areaText: string
  totalHead: number
  totalDse: number
  dsePerHa: number | null
  dseText: string
  pendingZones: string[]
  restDays: number | null
  pressureColor: string | null
  flockCount: number
  flocks: MapSummaryFlock[]
  hasWithholding: boolean
  withholdingFlocks: Array<{ id: string; name: string; withholdingUntil: string | null }>
  maxWithholdingUntil: string | null
  devices: MapSummaryDevice[]
  assetCount: number
  dimmed: boolean
}

export interface MapTransferEdge {
  id: string
  transfer: MapSummaryTransfer
  flock?: Pick<Flock, 'species' | 'breed'>
  fromZoneId: string
  toZoneId: string
  fromPoint: Point
  toPoint: Point
  fromZoneName: string
  toZoneName: string
  displayHeadcount: number | null
  isCamera: boolean
  curveIndex: number
  curveTotal: number
}

export interface MapTaskItem {
  id: string
  enterprise_id: string | null
  task_category: string
  activity_code: string
  title: string
  target_type: 'ZONE' | 'FLOCK' | 'FIXED_ASSET' | 'DEVICE' | 'NONE'
  target_id: string | null
  assignee_user_id: string | null
  planned_date: string | null
  completed_at?: string | null
  status: 'TODO' | 'IN_PROGRESS' | 'DONE' | 'CANCELLED'
  planned_qty: number | null
  actual_qty: number | null
  qty_unit: string
  weather_sensitive: boolean
  notes: string
  version: number
}

export interface MapMovementItem {
  id: string
  flock_id?: string
  flock_name?: string
  flock_number?: string
  event_type: string
  event_date: string
  headcount_delta: number
  from_zone_id?: string | null
  to_zone_id?: string | null
  source_ref_type: string
  source_ref_id: string | null
  source_ref_key: string | null
  unit_price?: number | null
  total_amount?: number | null
  notes: string
  created_at: string
}

export interface MapMemberItem {
  id: string
  user_id: string | null
  display_name: string
  identifier_hint?: string
  role: string
  status: 'active' | 'invited'
}

export interface MapBaseContext {
  zones: Zone[]
  flocks: Flock[]
  devices: Device[]
  enterprises: Enterprise[]
}
