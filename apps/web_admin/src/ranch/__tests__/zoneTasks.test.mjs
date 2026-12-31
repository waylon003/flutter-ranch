import assert from 'node:assert/strict'
import test from 'node:test'
import { indexTaskTargets, matchesZoneFilters, resolveTaskZoneId, summarizeZoneTasks } from '../map/zoneTasks.ts'

const targets = indexTaskTargets(
  [{ id: '1', zone_id: 'north' }, { id: '2', zone_id: null }],
  [{ id: '1', zone_id: 'south' }],
  [{ id: '1', zone_id: 'north' }],
)

test('按目标类型隔离相同 ID，跳过无分区、空目标和不存在的记录', () => {
  const resolve = (target_type, target_id) => resolveTaskZoneId({ target_type, target_id }, targets)
  assert.equal(resolve('ZONE', 'west'), 'west')
  assert.equal(resolve('FLOCK', '1'), 'north')
  assert.equal(resolve('FIXED_ASSET', '1'), 'south')
  assert.equal(resolve('DEVICE', '1'), 'north')
  assert.equal(resolve('FLOCK', '2'), null)
  assert.equal(resolve('ZONE', null), null)
  assert.equal(resolve('DEVICE', 'missing'), null)
  assert.equal(resolve('NONE', '1'), null)
})

test('仅统计未完成工单，计划日早于牧场今天才逾期，保留动态历史', () => {
  const tasks = [
    { target_type: 'ZONE', target_id: 'north', status: 'TODO', planned_date: '2026-12-29' },
    { target_type: 'FLOCK', target_id: '1', status: 'IN_PROGRESS', planned_date: '2026-12-30' },
    { target_type: 'DEVICE', target_id: '1', status: 'IN_PROGRESS', planned_date: '2026-12-29' },
    { target_type: 'FIXED_ASSET', target_id: '1', status: 'TODO', planned_date: null },
    { target_type: 'ZONE', target_id: 'south', status: 'DONE', planned_date: '2026-12-15' },
    { target_type: 'ZONE', target_id: 'west', status: 'CANCELLED', planned_date: '2026-12-29' },
    { target_type: 'NONE', target_id: null, status: 'TODO', planned_date: null },
  ]
  const zones = summarizeZoneTasks(tasks, targets, '2026-12-30')
  assert.equal(zones.size, 3)
  assert.deepEqual(zones.get('north').counts, { openTaskCount: 3, overdueTaskCount: 2, inProgressTaskCount: 2 })
  assert.deepEqual(zones.get('south').counts, { openTaskCount: 1, overdueTaskCount: 0, inProgressTaskCount: 0 })
  assert.deepEqual(zones.get('south').tasks, tasks.slice(3, 5))
  assert.equal(zones.get('west').counts.openTaskCount, 0)
  assert.equal(summarizeZoneTasks([], targets, '2026-12-30').size, 0)
})

test('有任务筛选与土地、业务、设备、畜群条件取交集', () => {
  const zone = { id: 'north', enterprise_id: 'sheep' }
  const filters = { hasTasksOnly: true, hasFlocksOnly: true, hasDevicesOnly: true, enterpriseId: 'sheep', landUse: 'PASTURE' }
  assert.equal(matchesZoneFilters(zone, filters, 1, 1, 1), true)
  assert.equal(matchesZoneFilters(zone, filters, 1, 1, 0), false)
  assert.equal(matchesZoneFilters(zone, filters, 0, 1, 1), false)
  assert.equal(matchesZoneFilters(zone, filters, 1, 0, 1), false)
  assert.equal(matchesZoneFilters(zone, { ...filters, enterpriseId: 'crops' }, 1, 1, 1), false)
  assert.equal(matchesZoneFilters(zone, { ...filters, landUse: 'CROP' }, 1, 1, 1), false)
  assert.equal(matchesZoneFilters(zone, { ...filters, hasTasksOnly: false }, 1, 1, 0), true)
})
