// 在 apps/web_admin 中构建后运行 node src/ranch/__tests__/mapWeather.e2e.mjs
import assert from 'node:assert/strict'
import { chromium } from 'playwright'
import { preview } from 'vite'
import { addDaysIso, todayIso } from '../date.ts'

const timeZone = 'Pacific/Auckland'
const beforeMidnight = new Date('2026-12-29T10:59:00Z')
const today = todayIso(timeZone, beforeMidnight)
const ranch = { id: 'farm', name: 'Hill Farm', time_zone: timeZone, longitude: 149.12, latitude: -35.27 }
const zones = ['north', 'south'].map((id, i) => {
  const x = 149.11 + i * 0.012
  return { id, name: id, land_use: 'PASTURE', area_ha: 40, version: 1, boundary_geojson: {
    type: 'Polygon', coordinates: [[[x, -35.27], [x + .01, -35.27], [x + .01, -35.28], [x, -35.28], [x, -35.27]]],
  } }
})
const target = { id: 'item', name: 'Gate', zone_id: 'north', status: 'active' }
const tasks = ['ZONE', 'FLOCK', 'FIXED_ASSET', 'DEVICE'].map((type, i) => ({
  id: 't' + i, title: 'Check ' + type, task_category: 'GENERAL', target_type: type,
  target_id: i ? target.id : 'north', status: i === 1 ? 'IN_PROGRESS' : 'TODO',
  planned_date: addDaysIso(today, i - 1), photos: [], cost_items: [], notes: '', version: 1,
}))
const forecast = Array.from({ length: 7 }, (_, i) => ({
  date: addDaysIso(today, i), low_c: 9, high_c: 16,
  rain_warning: i === 1, precipitation_probability: i === 1 ? 85 : 0, rain_mm: i === 1 ? 7.5 : 0,
}))
const perms = { task: { level: 'admin', scope: 'all' }, asset: { level: 'read' }, finance: { level: 'none' }, iot: { level: 'read' } }
const data = {
  me: { id: 'u', active_ranch_id: ranch.id, display_name: 'Owner' },
  ranches: [{ ranch, role: 'owner', effective_perms: perms }],
  zones, tasks, flocks: [{ ...target, name: 'Ewes', quantity: 12, species: 'SHEEP' }],
  devices: [{ ...target, product_type: 'ai_camera' }], 'fixed-assets': [{ ...target, status: 'ACTIVE' }],
  weather: { available: true, current: { temperature_c: 12, condition_code: 'CLEAR' }, forecast },
  'map-summary': null,
}

const server = await preview({ preview: { host: '127.0.0.1', port: 0 }, logLevel: 'error' })
const base = 'http://127.0.0.1:' + server.httpServer.address().port
const browser = await chromium.launch({ channel: 'chrome', args: ['--enable-unsafe-swiftshader'] })
const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, timezoneId: 'America/Los_Angeles' })
const errors = []
const statuses = []
const id = key => page.getByTestId(key)
const click = key => id(key).click()
const hidden = key => id(key).waitFor({ state: 'hidden' })
page.setDefaultTimeout(12000)
page.on('pageerror', e => errors.push(e.message))
page.on('console', msg => { if (msg.type() === 'error') errors.push(msg.text()) })
page.on('response', res => {
  if (res.url().includes('/api/')) statuses.push([new URL(res.url()).pathname, res.status()])
})
try {
  await page.clock.setFixedTime(beforeMidnight)
  await page.addInitScript(() => {
    sessionStorage.setItem('moxton.ranch.session', JSON.stringify({ access_token: 'mock', refresh_token: 'mock' }))
  })
  await page.route('https://maps.googleapis.com/**', route =>
    route.fulfill({ contentType: 'application/javascript', body: 'window.gm_authFailure()' }))
  await page.route(/(?:arcgisonline\.com|arcgis\.com)\/.*\/tile\//, route => route.fulfill({ body: '' }))
  await page.route('**/api/v1/**', route => {
    const key = new URL(route.request().url()).pathname.split('/').at(-1)
    if (key === 'tasks' && route.request().method() === 'POST') {
      tasks.push({ ...tasks[0], ...route.request().postDataJSON(), id: 'created' })
      return route.fulfill({ status: 201, json: tasks.at(-1) })
    }
    return route.fulfill({ json: key in data ? data[key] : [] })
  })
  await page.goto(base + '/ranch/zones')
  await id('map-tasks-north').waitFor()
  assert.match(await id('map-tasks-north').innerText(), /4 任务/)
  assert.match(await id('map-tasks-north').getAttribute('class'), /is-overdue/)
  await id('map-tasks-north').hover()
  await click('weather-forecast-trigger')
  const weather = id('weather-forecast-popover')
  await weather.waitFor()
  assert.equal(await page.getByTestId(/^weather-forecast-day-/).count(), 7)
  assert.match(await weather.innerText(), /今天\s+无雨\s+9° \/ 16°\s+明天\s+85% · 7.5 mm/)
  assert.match(await id('weather-forecast-day-' + forecast[1].date).getAttribute('class'), /is-warning/)
  await click('weather-forecast-trigger')
  await click('map-filter-btn')
  await click('map-filter-has-tasks')
  await hidden('map-zone-label-south')
  await page.keyboard.press('Escape')
  await click('map-view-3d')
  await id('map3d-tasks-north').hover()
  assert.match(await id('map3d-hover').innerText(), /待办 4 · 逾期 1/)
  assert.equal(await id('map3d-label-south').count(), 0)
  await click('map-filter-btn')
  await click('map-filter-clear-btn')
  await page.keyboard.press('Escape')
  await id('map3d-label-south').waitFor()
  await click('map3d-tasks-north')
  await id('zone-tab-activity').waitFor()
  assert.match(await id('zone-activity-task-summary').innerText(), /待办 4 · 逾期 1\s*· 进行中 1/)
  for (const task of tasks) await id('zone-activity-task-' + task.id).waitFor()
  await page.waitForFunction(() => document.querySelector('[data-testid="map3d-canvas"]')?.dataset.flying === 'false')
  const canvas = await id('map3d-canvas').boundingBox()
  const label = await id('map3d-label-north').boundingBox()
  assert.ok(Math.abs(label.x + label.width / 2 - canvas.x - canvas.width / 2) < 4)
  await click('zone-activity-task-t2')
  await id('task-locate-3d').waitFor()
  assert.equal(page.url(), base + '/ranch/tasks?task_id=t2')
  await click('zone-badge-north')
  await id('zone-tab-activity').waitFor()
  assert.equal(page.url(), base + '/ranch/zones?zone_id=north&tab=activity')
  assert.equal(await id('map-view-2d').getAttribute('aria-pressed'), 'true')
  await click('zone-activity-task-t3')
  await click('task-locate-3d')
  await id('zone-tab-activity').waitFor()
  await id('map3d-tasks-north').waitFor()
  assert.equal(page.url(), base + '/ranch/zones?zone_id=north&view=3d&tab=activity')
  await click('zone-tab-quick-task-btn')
  await id('quick-task-title-input').fill('Check fence')
  await click('quick-task-submit-btn')
  await id('zone-activity-task-created').waitFor()
  assert.equal(tasks.at(-1).planned_date, today)
  assert.match(await id('map3d-tasks-north').innerText(), /5 任务/)
  await click('map-view-2d')
  const focused = await id('map-tasks-north').boundingBox()
  assert.ok(Math.abs(focused.x + focused.width / 2 - canvas.x - canvas.width / 2) < 30)
  await click('map-tasks-north')
  await id('zone-tab-activity').waitFor()
  assert.match(await id('map-tasks-north').innerText(), /5 任务/)
  await page.clock.setFixedTime(new Date('2026-12-29T11:01:00Z'))
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')))
  assert.match(await id('zone-activity-task-summary').innerText(), /待办 5 · 逾期 3/)
  await click('weather-forecast-trigger')
  assert.match(await id('weather-forecast-day-' + forecast[1].date).innerText(), /今天/)
  await click('weather-forecast-trigger')
  perms.task.level = 'read'
  await page.evaluate(() => localStorage.setItem('moxton.locale', 'en-AU'))
  await page.reload()
  await id('zone-activity-task-t1').waitFor()
  assert.equal(await id('zone-tab-quick-task-btn').count(), 0)
  await click('weather-forecast-trigger')
  assert.match(await weather.innerText(), /Today\s+85% · 7.5 mm[\s\S]*Tomorrow\s+Dry[\s\S]*Fri 01\/01/)
  perms.task.level = 'none'
  const before = statuses.length
  await page.reload()
  await id('zone-tab-activity').waitFor()
  await click('map-filter-btn')
  await id('map-filter-popover').waitFor()
  for (const key of ['map-filter-has-tasks', 'map-tasks-north', 'map3d-tasks-north', 'zone-tab-quick-task-btn', 'zone-all-tasks']) {
    assert.equal(await id(key).count(), 0, key)
  }
  assert.ok(!statuses.slice(before).some(([path]) => path.endsWith('/tasks')))
  assert.deepEqual(errors, [])
  console.log('通过：天气、筛选、双向定位、快速派单刷新、任务权限，控制台错误 0')
} catch (error) {
  console.error('接口状态', statuses.slice(-22), '页面提示', await page.locator('[role="alert"]:visible, .n-message:visible').allTextContents(), errors)
  throw error
} finally {
  await browser.close()
  await server.close()
}
