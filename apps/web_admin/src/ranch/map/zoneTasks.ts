import type { Zone } from '../workspace'
import type { MapFilters, MapTaskItem, ZoneTaskCounts } from './types'

type Located = { id: string; zone_id: string | null }
type Target = Pick<MapTaskItem, 'target_type' | 'target_id'>

export function indexTaskTargets(flocks: Located[], fixedAssets: Located[], devices: Located[]) {
  const index = (items: Located[]) => new Map(items.map(item => [item.id, item.zone_id]))
  return { FLOCK: index(flocks), FIXED_ASSET: index(fixedAssets), DEVICE: index(devices) }
}

export type TaskTargets = ReturnType<typeof indexTaskTargets>

export function resolveTaskZoneId(task: Target, targets: TaskTargets): string | null {
  const { target_id: id, target_type: type } = task
  if (!id || type === 'NONE') return null
  if (type === 'ZONE') return id
  return targets[type]?.get(id) || null
}

export function isTaskOverdue(task: Pick<MapTaskItem, 'planned_date'>, localToday: string) {
  return Boolean(task.planned_date && task.planned_date < localToday)
}

export function summarizeZoneTasks(tasks: MapTaskItem[], targets: TaskTargets, localToday: string) {
  const byZone = new Map<string, { counts: ZoneTaskCounts; tasks: MapTaskItem[] }>()
  for (const task of tasks) {
    const id = resolveTaskZoneId(task, targets)
    if (!id) continue
    let group = byZone.get(id)
    if (!group) {
      group = { counts: { openTaskCount: 0, overdueTaskCount: 0, inProgressTaskCount: 0 }, tasks: [] }
      byZone.set(id, group)
    }
    // 动态保留历史工单，角标和筛选只统计未完成工单。
    group.tasks.push(task)
    if (task.status !== 'TODO' && task.status !== 'IN_PROGRESS') continue
    group.counts.openTaskCount++
    if (task.status === 'IN_PROGRESS') group.counts.inProgressTaskCount++
    if (isTaskOverdue(task, localToday)) group.counts.overdueTaskCount++
  }
  return byZone
}

export function matchesZoneFilters(
  zone: Zone, filters: MapFilters, flockCount: number, deviceCount: number, openTaskCount: number,
) {
  return (!filters.enterpriseId || zone.enterprise_id === filters.enterpriseId)
    && (!filters.landUse || (zone.land_use || 'PASTURE') === filters.landUse)
    && (!filters.hasFlocksOnly || flockCount > 0)
    && (!filters.hasDevicesOnly || deviceCount > 0)
    && (!filters.hasTasksOnly || openTaskCount > 0)
}
