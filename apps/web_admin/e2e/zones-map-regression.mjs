import assert from 'node:assert/strict'
import { mkdir } from 'node:fs/promises'
import { resolve } from 'node:path'
import { createServer, preview } from 'vite'
import { chromium } from 'playwright'
import { fillInputByTestId } from './controls.mjs'

const output = resolve('output/playwright')
const satellite = process.argv.includes('--satellite')
const deviceScaleFactor = process.argv.includes('--hidpi') ? 2 : 1
const tileUrl = /(?:arcgisonline\.com|arcgis\.com)\/.*\/tile\//

function makeFixture() {
  const ranchId = 'ranch-demo-1'
  const today = new Date().toISOString().slice(0, 10)
  const twoDaysAgo = new Date(Date.now() - 2 * 86_400_000).toISOString().slice(0, 10)
  const fiveDaysAgo = new Date(Date.now() - 5 * 86_400_000).toISOString().slice(0, 10)
  const futureWhp = new Date(Date.now() + 14 * 86_400_000).toISOString().slice(0, 10)

  const zones = [
    {
      id: 'zone-north',
      name: 'North Creek',
      version: 1,
      area_ha: 42.5,
      land_use: 'PASTURE',
      enterprise_id: 'ent-sheep',
      boundary_geojson: {
        type: 'Polygon',
        coordinates: [[[149.11, -35.27], [149.12, -35.27], [149.12, -35.28], [149.11, -35.28], [149.11, -35.27]]],
      },
    },
    {
      id: 'zone-south',
      name: 'South Flat',
      version: 1,
      area_ha: 31.2,
      land_use: 'PASTURE',
      enterprise_id: 'ent-sheep',
      boundary_geojson: {
        type: 'Polygon',
        coordinates: [[[149.122, -35.27], [149.132, -35.27], [149.132, -35.28], [149.122, -35.28], [149.122, -35.27]]],
      },
    },
    {
      id: 'zone-west',
      name: 'West Hill',
      version: 1,
      area_ha: 28.0,
      land_use: 'FODDER',
      enterprise_id: 'ent-sheep',
      boundary_geojson: {
        type: 'Polygon',
        coordinates: [[[149.11, -35.282], [149.12, -35.282], [149.12, -35.292], [149.11, -35.292], [149.11, -35.282]]],
      },
    },
    {
      id: 'zone-east',
      name: 'East Dam',
      version: 1,
      area_ha: 19.8,
      land_use: 'CROP',
      enterprise_id: null,
      boundary_geojson: {
        type: 'Polygon',
        coordinates: [[[149.122, -35.282], [149.132, -35.282], [149.132, -35.292], [149.122, -35.292], [149.122, -35.282]]],
      },
    },
    {
      id: 'zone-yard',
      name: 'Main Yards',
      version: 1,
      area_ha: 4.6,
      land_use: 'YARD',
      enterprise_id: null,
      boundary_geojson: {
        type: 'Polygon',
        coordinates: [[[149.134, -35.275], [149.14, -35.275], [149.14, -35.283], [149.134, -35.283], [149.134, -35.275]]],
      },
    },
  ]

  // 在线视觉验收使用堪培拉以北的农牧区，保持原始分区相对位置。
  if (satellite) for (const zone of zones) {
    for (const point of zone.boundary_geojson.coordinates[0]) {
      point[0] -= .21
      point[1] += .36
    }
  }
  const enterprises = [
    {
      id: 'ent-sheep',
      ranch_id: ranchId,
      name: 'Merino Wool',
      category: 'SHEEP',
      unit_basis: 'DSE',
      is_active: true,
      created_at: `${fiveDaysAgo}T00:00:00Z`,
      updated_at: `${fiveDaysAgo}T00:00:00Z`,
    },
  ]

  const flocks = [
    {
      id: 'flock-ewes',
      name: 'Breeding Ewes',
      number: 'EW-01',
      breed: 'Merino',
      flock_type: 'breeding',
      livestock_class: 'Adult Ewes',
      species: 'SHEEP',
      zone_id: 'zone-north',
      enterprise_id: 'ent-sheep',
      quantity: 470,
      dse_per_head: 1.4,
      status: 'active',
      health_status: 'healthy',
      version: 1,
      in_withholding: true,
      withholding_until: futureWhp,
    },
    {
      id: 'flock-wethers',
      name: 'Autumn Wethers',
      number: 'WT-02',
      breed: 'Poll Merino',
      flock_type: 'wethers',
      livestock_class: 'Wethers',
      species: 'SHEEP',
      zone_id: 'zone-west',
      enterprise_id: 'ent-sheep',
      quantity: 220,
      dse_per_head: 1.0,
      status: 'active',
      health_status: 'healthy',
      version: 1,
      in_withholding: false,
      withholding_until: null,
    },
  ]

  const devices = [
    {
      id: 'dev-cam-1',
      name: 'North Gate Counter',
      device_sn: 'CAM-9001',
      product_type: 'ai_camera',
      zone_id: 'zone-north',
      status: 'active',
    },
  ]

  const fixedAssets = [
    {
      id: 'asset-shed-1',
      name: 'Shearing Shed',
      identifier: 'BLD-01',
      asset_group: 'BUILDING',
      status: 'ACTIVE',
      zone_id: 'zone-north',
    },
  ]

  const inventories = [
    {
      id: 'inv-drench-1',
      ranch_id: ranchId,
      category: 'LIVESTOCK_TREATMENT',
      name: 'Cydectin Oral Drench',
      batch_no: 'CY-2026',
      unit: 'ml',
      remaining_qty: 5000,
      meat_whp_days: 7,
      esi_days: 14,
      is_active: true,
    },
  ]

  const recentTransfers = [
    {
      id: 'tr-rest-1',
      from_zone_id: 'zone-south',
      to_zone_id: 'zone-north',
      flock_id: 'flock-ewes',
      flock_name: 'Breeding Ewes',
      headcount_delta: 0,
      source_ref_type: 'MANUAL',
      source_ref_id: null,
      source_ref_key: null,
      event_date: fiveDaysAgo,
      created_at: `${fiveDaysAgo}T09:00:00Z`,
    },
    {
      id: 'tr-west-1',
      from_zone_id: 'zone-east',
      to_zone_id: 'zone-west',
      flock_id: 'flock-wethers',
      flock_name: 'Autumn Wethers',
      headcount_delta: 0,
      source_ref_type: 'CAMERA_SESSION',
      source_ref_id: 'dev-cam-1',
      source_ref_key: 'sess-1',
      event_date: twoDaysAgo,
      created_at: `${twoDaysAgo}T11:30:00Z`,
    },
  ]

  function buildSummary() {
    return {
      zones: zones.map(z => {
        const zFlocks = flocks.filter(f => f.zone_id === z.id && f.status === 'active')
        const totalHead = zFlocks.reduce((s, f) => s + (f.quantity ?? 0), 0)
        const totalDse = zFlocks.reduce((s, f) => s + (f.quantity ?? 0) * (f.dse_per_head ?? 0), 0)
        return {
          id: z.id,
          name: z.name,
          area_ha: z.area_ha,
          target_dse_per_ha: null,
          last_grazed_at: totalHead ? null : fiveDaysAgo,
          zone_withholding_until: null,
          total_head: totalHead,
          total_dse: totalDse,
          dse_per_ha: z.area_ha ? totalDse / z.area_ha : null,
          flocks: zFlocks.map(f => ({
            id: f.id,
            name: f.name,
            quantity: f.quantity,
            dse_per_head: f.dse_per_head,
            in_withholding: f.in_withholding,
            withholding_until: f.withholding_until,
          })),
        }
      }),
      devices: devices.map(d => ({ ...d, online: true })),
      recent_transfers: recentTransfers,
      pins: [], pending_transfer_tasks: [],
    }
  }

  return {
    ranchId,
    today,
    fiveDaysAgo,
    futureWhp,
    zones,
    enterprises,
    flocks,
    devices,
    fixedAssets,
    inventories,
    recentTransfers,
    buildSummary,
  }
}

async function checkSandbox(page) {
  const id = name => page.getByTestId(name)
  const canvas = id('map3d-canvas')
  const fullscreen = id('map3d-fullscreen-btn')
  async function checkFullscreen(active) {
    assert.equal(await fullscreen.getAttribute('aria-pressed'), String(active))
    await page.waitForFunction(expected => {
      const el = document.querySelector('[data-testid="map3d-canvas"]')
      const rect = el.getBoundingClientRect()
      const fillsView = rect.x === 0 && rect.y === 0 && rect.width === innerWidth && rect.height === innerHeight
      return fillsView === expected && el.width === rect.width * devicePixelRatio && el.height === rect.height * devicePixelRatio
    }, active)
  }
  async function fullscreenShot(name) {
    await checkFullscreen(true)
    await page.screenshot({path:resolve(output, 'map3d-fullscreen-' + (satellite ? 'satellite-' : 'offline-') + name + '.png')})
  }
  const drawer = id('zone-detail-drawer')
  const modal = id('zone-flocks-modal')
  const finishFlight = () => page.waitForFunction(() =>
    document.querySelector('[data-testid="map3d-canvas"]')?.dataset.flying === 'false')
  const close = async locator => {
    await page.keyboard.press('Escape')
    await locator.waitFor({ state: 'hidden' })
    if (await canvas.isVisible()) assert.equal(await id('map-topbar').isVisible(), (await fullscreen.getAttribute('aria-pressed')) === 'false')
  }
  const search = async (query, key) => {
    await id('map-paddock-search-input').click()
    await id('map-paddock-search-input').fill(query)
    await id('map-search-result-' + key).click()
  }
  assert.equal(await id('map-view-2d').getAttribute('aria-pressed'), 'true')
  assert.deepEqual(await page.evaluate(() => performance.getEntriesByType('resource')
    .filter(entry => /RanchSandbox3D|\/three[._-]|\/lerc|terrain\.ts|arcgis.*\/tile\//i.test(entry.name)).map(entry => entry.name)), [])
  await id('map-view-3d').click()
  await id('map3d-zone-zone-north').waitFor()
  const terrainReady = () => page.waitForFunction(() => {
    const mode = document.querySelector('[data-testid="map3d-canvas"]')?.dataset.terrain
    return mode === 'satellite' || mode === 'offline'
  }, undefined, { timeout: 35000 })
  await terrainReady()
  assert.equal(await canvas.getAttribute('data-terrain'), satellite ? 'satellite' : 'offline')
  assert.equal(await canvas.getAttribute('data-ready'), 'true')
  const resolution = await canvas.evaluate(el => [el.width / el.clientWidth, el.height / el.clientHeight])
  assert.deepEqual(resolution, [deviceScaleFactor, deviceScaleFactor])
  await id('weather-forecast-trigger').waitFor()
  assert.ok(await page.evaluate(() => performance.getEntriesByType('resource')
    .some(entry => /\/three[._-]/i.test(entry.name))), 'Three.js should load on demand')
  assert.match(await id('map3d-label-zone-north').innerText(), /W.*470/s)
  assert.equal(await id('map-grid-background').isVisible(), false)
  async function checkAutoLighting() {
    const auto = id('map3d-lighting-auto')
    assert.equal(await auto.getAttribute('aria-pressed'), 'true')
    const time = (await auto.getAttribute('title'))?.match(/\d{2}:\d{2}/)?.[0]
    assert.ok(time)
    const expected = time >= '06:00' && time < '17:30' ? 'day'
      : time >= '17:30' && time < '19:30' ? 'dusk' : 'night'
    assert.equal(await id('map3d-view').getAttribute('data-lighting'), expected)
  }
  await checkAutoLighting()
  async function selectLighting(mode) {
    const button = id('map3d-lighting-' + mode)
    await button.click()
    assert.equal(await button.getAttribute('aria-pressed'), 'true')
    // 等待 700 ms 过渡后的首个渲染帧，避免截图留在上一档。
    await page.evaluate(() => new Promise(done => setTimeout(() => requestAnimationFrame(done), 700)))
  }
  async function lightingShots(device) {
    for (const mode of ['day','dusk','night']) {
      await selectLighting(mode)
      assert.equal(await id('map3d-view').getAttribute('data-lighting'), mode)
      await page.screenshot({ path: resolve(output, 'map3d-' + (satellite ? 'satellite-' : 'offline-') + device + '-' + mode + '.png') })
    }
    await selectLighting('auto')
    await checkAutoLighting()
    await selectLighting('day')
  }
  await lightingShots('desktop')
  const measureFps = async device => console.log('3D',device,await canvas.getAttribute('data-terrain'),'fps', await page.evaluate(async () => {
    const start=performance.now()
    let frames=0
    while(performance.now()-start<1500) {
      await new Promise(requestAnimationFrame)
      frames++
    }
    return Math.round(frames * 1000/(performance.now()-start))
  }))
  await measureFps('desktop')
  await checkFullscreen(false)
  if (satellite) {
    // 实景样点上，手动转场牧道穿过北侧两块草地之间的空隙。
    await canvas.hover({position:{x:528,y:313}})
    assert.equal(await canvas.getAttribute('data-hovered-route'), 'tr-rest-1')
    await page.screenshot({path:resolve(output,'map3d-trail-hover.png')})
    await canvas.hover({position:{x:100,y:490}})
    assert.equal(await canvas.getAttribute('data-hovered-route'),null)
    await canvas.dragTo(canvas, {sourcePosition:{x:100,y:490},targetPosition:{x:100,y:400}})
    await id('map3d-lighting-dusk').click()
    await measureFps('orbit')
    await page.screenshot({path:resolve(output,'map3d-horizon.png')})
    await fullscreen.click()
    await fullscreenShot('desktop-dusk')
    await fullscreen.click()
    await checkFullscreen(false)
    await id('map3d-lighting-day').click()
    await id('map3d-reset-btn').click()
    await finishFlight()
  }
  await fullscreen.click()
  await fullscreenShot('desktop-day')
  assert.equal(await id('map-topbar').isVisible(), false)
  await fullscreen.click()
  await checkFullscreen(false)
  const tone = () => id('map3d-label-zone-south').evaluate(el => el.style.getPropertyValue('--tone'))
  const original = await tone()
  for (const [mode, color] of [['enterprise', '#F39A50'], ['land_use', '#3FB97A'], ['stocking', '#60A5FA'], ['zone', original]]) {
    await id('map-color-mode-select').click()
    await id('map-color-mode-select-option-' + mode).click()
    assert.equal(await tone(), color)
  }
  await id('map-filter-btn').click()
  await id('map-filter-has-flocks').click()
  await id('map3d-label-zone-south').waitFor({ state: 'detached' })
  await id('map-filter-clear-btn').click()
  await close(id('map-filter-popover'))
  await fullscreen.click()
  await checkFullscreen(true)
  const south = await id('map3d-zone-zone-south').boundingBox()
  const view = await canvas.boundingBox()
  const position = { x: south.x + south.width / 2 - view.x, y: south.y + south.height + 20 - view.y }
  await canvas.hover({ position })
  assert.match(await id('map3d-hover').innerText(), /South Flat/)
  await canvas.click({ position })
  await drawer.waitFor()
  await id('zone-detail-fit-btn').click()
  await finishFlight()
  const focused = await id('map3d-zone-zone-south').boundingBox()
  const resized = await canvas.boundingBox()
  assert.ok(Math.abs(focused.x + focused.width / 2 - resized.x - resized.width / 2) < 3)
  await close(drawer)
  await id('map3d-reset-btn').click()
  await finishFlight()
  if (satellite) await page.screenshot({path:resolve(output,'map3d-trail-selected.png')})
  await id('map3d-flocks-zone-north').click()
  await modal.waitFor()
  await id('zone-flocks-modal-open-drawer-btn').click()
  await drawer.waitFor()
  await close(drawer)
  await fullscreen.click()
  await checkFullscreen(false)
  await search('Breeding Ewes','flock-flock-ewes')
  await modal.waitFor()
  assert.equal(await id('zone-modal-flock-row-flock-ewes').getAttribute('data-highlighted'), 'true')
  await id('zone-modal-flock-transfer-flock-ewes').click()
  await id('map-transfer-whp-warning').waitFor()
  await close(id('map-transfer-confirm-modal'))
  await search('North Gate Counter','device-dev-cam-1')
  await id('zone-tab-devices').waitFor()
  assert.equal(await id('map3d-devices-btn').getAttribute('aria-pressed'), 'true')
  await close(drawer)
  await id('map3d-devices-btn').click()
  await search('South Flat','zone-south')
  await drawer.waitFor()
  await close(drawer)
  await id('map-overview-drawer-btn').click()
  await id('overview-zone-item-zone-west').click()
  await drawer.waitFor()
  await close(drawer)
  await id('map-paddock-search-input').click()
  await id('map-paddock-search-results').waitFor()
  await close(id('map-paddock-search-results'))
  await page.keyboard.press('Escape')
  await checkFullscreen(false)
  await page.setViewportSize({ width: 1024, height: 768 })
  await id('map3d-reset-btn').click()
  await finishFlight()
  await id('map3d-zone-zone-south').waitFor()
  for (const key of ['map-view-2d','map-view-3d','weather-forecast-trigger','map-color-mode-select','map-paddock-search-input',
    'map3d-lighting-auto','map3d-lighting-day','map3d-lighting-dusk','map3d-lighting-night',
    'map3d-reset-btn','map3d-fullscreen-btn','map3d-devices-btn','map3d-zone-zone-south','map3d-flocks-zone-north','map-edit-mode-btn']) {
    const box = await id(key).boundingBox()
    assert.ok(box && box.width >= 40 && box.height >= 40 && box.x + box.width <= 1024, key + ' touch target')
  }
  await lightingShots('ipad')
  await measureFps('ipad')
  await fullscreen.click()
  await fullscreenShot('ipad-day')
  await id('map3d-zone-zone-south').click()
  await drawer.waitFor()
  await id('zone-detail-fit-btn').click()
  await finishFlight()
  await page.screenshot({path:resolve(output,'map3d-fullscreen-ipad-drawer.png')})
  await close(drawer)
  await id('map3d-reset-btn').click()
  await finishFlight()
  await id('map3d-flocks-zone-north').click()
  await modal.waitFor()
  await close(modal)
  await checkFullscreen(true)
  await fullscreen.click()
  await checkFullscreen(false)
  await fullscreen.click()
  await checkFullscreen(true)
  await id('hud-2d').click()
  await id('map-edit-mode-btn').click()
  await id('zone-edit-dock').waitFor()
  await canvas.waitFor({ state: 'detached' })
  await close(id('zone-edit-dock'))
  assert.equal(await id('map-view-2d').getAttribute('aria-pressed'), 'true')
  assert.equal((await id('map-grid-background').boundingBox()).y, 0)
  await id('map-fullscreen-btn').click()
  assert.ok((await id('map-grid-background').boundingBox()).y > 0)
  await page.setViewportSize({ width: 1440, height: 900 })
  if (satellite) await page.route(tileUrl, route => route.fulfill({status:200,body:''}))
  await id('map-view-3d').click()
  await terrainReady()
  assert.equal(await canvas.getAttribute('data-terrain'), 'offline')
  await page.screenshot({path:resolve(output,'map3d-fallback.png')})
  await page.waitForFunction(() => document.querySelector('[data-testid="map3d-canvas"]')?.dataset.ready === 'true')
  await canvas.evaluate(el => el.getContext('webgl2').getExtension('WEBGL_lose_context').loseContext())
  await id('map3d-unavailable').waitFor()
  await id('map3d-fallback-btn').click()
  await page.evaluate(() => {
    const getContext = HTMLCanvasElement.prototype.getContext
    HTMLCanvasElement.prototype.getContext = function (type, options) {
      return type === 'webgl2' ? null : getContext.call(this, type, options)
    }
  })
  await id('map-view-3d').click()
  await id('map3d-unavailable').waitFor()
  await id('map3d-fallback-btn').click()
  await id('map-grid-background').waitFor()
  await page.reload()
  await id('map-zone-label-zone-north').waitFor()
}

async function run() {
  await mkdir(output, { recursive: true })
  process.env.VITE_GOOGLE_MAPS_API_KEY = ''
  const server = { host: '127.0.0.1', port: 0, strictPort: false }
  const dist = process.argv.includes('--dist')
  const vite = dist ? await preview({preview:server,logLevel:'error'}) : await createServer({server,logLevel:'error'})
  if (!dist) await vite.listen()
  const baseUrl = `http://127.0.0.1:${vite.httpServer.address().port}`
  const browser = await chromium.launch({ channel: 'chrome', args: ['--enable-unsafe-swiftshader'] })
  const apiStatuses = []

  try {
    const fixture = makeFixture()
    const createdPayloads = []
    const appliedTreatments = []
    const postedTransfers = []
    const pageErrors = []

    const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, locale: 'zh-CN', deviceScaleFactor })
    page.setDefaultTimeout(10000)
    if (!satellite) await page.route(tileUrl, route => route.fulfill({status:200,body:''}))
    page.on('requestfailed', req => {if (tileUrl.test(req.url()) && req.failure()?.errorText !== 'net::ERR_ABORTED') console.warn(req.failure()?.errorText,req.url())})
    // 发布包保留地图密钥，测试中模拟卫星地图授权失败，回退至可复现的网格。
    if (dist) await page.route('https://maps.googleapis.com/**', route =>
      route.fulfill({ contentType: 'application/javascript', body: 'window.gm_authFailure()' }))
    page.on('pageerror', err => pageErrors.push(err.message))
    page.on('console', msg => {
      if (msg.type() === 'error') { pageErrors.push(msg.text()); console.error(msg.text().slice(0,500)) }
      if (msg.type() === 'warning' && /THREE|WebGL|Error/.test(msg.text())) console.warn(msg.text())
    })
    page.on('response', res => {
      if(tileUrl.test(res.url()))apiStatuses.push(res.url()+' -> '+res.status())
      if (res.url().includes('/api/')) apiStatuses.push(`${res.request().method()} ${new URL(res.url()).pathname} -> ${res.status()}`)
    })

    await page.addInitScript(() => {
      window.sessionStorage.setItem(
        'moxton.ranch.session',
        JSON.stringify({ access_token: 'mock-access', refresh_token: 'mock-refresh' }),
      )
    })

    await page.route('**/api/v1/**', async route => {
      const req = route.request()
      const method = req.method()
      const pathname = new URL(req.url()).pathname

      if (pathname.endsWith('/me')) {
        return route.fulfill({
          json: {
            id: 'owner-1',
            display_name: 'Owner Demo',
            email: 'owner@example.test',
            locale: 'zh-CN',
            active_ranch_id: fixture.ranchId,
          },
        })
      }
      if (pathname.endsWith('/ranches')) {
        return route.fulfill({
          json: [
            {
              ranch: {
                id: fixture.ranchId,
                name: 'Glenwood Station',
                locality: 'Canberra',
                state_code: 'ACT',
                time_zone: 'Australia/Sydney',
                longitude: satellite ? 148.914 : 149.124,
                latitude: satellite ? -34.92 : -35.28,
              },
              role: 'owner',
            },
          ],
        })
      }
      if (pathname.endsWith('/me/ranch-invitations')) return route.fulfill({ json: [] })
      if (pathname.endsWith('/weather')) return route.fulfill({ json: {
        available: true, current: {temperature_c:24,condition_code:'CLEAR'}, forecast:[]
      } })
      if (pathname.endsWith('/enterprises')) return route.fulfill({ json: fixture.enterprises })
      if (pathname.endsWith('/devices')) return route.fulfill({ json: fixture.devices })
      if (pathname.endsWith('/flocks')) return route.fulfill({ json: fixture.flocks })
      if (pathname.endsWith('/fixed-assets')) return route.fulfill({ json: fixture.fixedAssets })
      if (pathname.endsWith('/tasks')) return route.fulfill({ json: [] })
      if (pathname.endsWith('/members')) return route.fulfill({ json: [] })
      if (pathname.endsWith('/inventories')) return route.fulfill({ json: fixture.inventories })
      if (pathname.endsWith('/zones/map-summary')) return route.fulfill({ json: fixture.buildSummary() })

      if (pathname.endsWith('/zones') && method === 'GET') {
        return route.fulfill({ json: fixture.zones })
      }
      if (pathname.endsWith('/zones') && method === 'POST') {
        const body = req.postDataJSON()
        createdPayloads.push(body)
        const created = {
          id: 'zone-created-' + (fixture.zones.length + 1),
          name: body.name,
          version: 1,
          area_ha: body.area_ha ?? null,
          land_use: body.land_use ?? 'PASTURE',
          enterprise_id: body.enterprise_id ?? null,
          boundary_geojson: body.boundary_geojson ?? null,
        }
        fixture.zones.push(created)
        return route.fulfill({ status: 201, json: created })
      }
      if (pathname.includes('/flocks/') && pathname.endsWith('/movements') && method === 'GET') {
        const flockId = pathname.split('/flocks/')[1].split('/')[0]
        const tr = fixture.recentTransfers.find(item => item.flock_id === flockId)
        return route.fulfill({
          json: tr
            ? [
                {
                  id: tr.id,
                  flock_id: flockId,
                  event_type: 'TRANSFER',
                  event_date: tr.event_date,
                  headcount_delta: 0,
                  from_zone_id: tr.from_zone_id,
                  to_zone_id: tr.to_zone_id,
                  source_ref_type: tr.source_ref_type,
                  source_ref_id: tr.source_ref_id,
                  source_ref_key: tr.source_ref_key,
                  notes: '',
                  created_at: tr.created_at,
                },
              ]
            : [],
        })
      }
      if (pathname.includes('/flocks/') && pathname.endsWith('/movements') && method === 'POST') {
        const body = req.postDataJSON()
        postedTransfers.push(body)
        return route.fulfill({ status: 201, json: { id: 'mov-new-' + postedTransfers.length, ...body } })
      }
      if (pathname.includes('/inventories/') && pathname.endsWith('/apply') && method === 'POST') {
        const body = req.postDataJSON()
        appliedTreatments.push(body)
        return route.fulfill({ status: 201, json: { id: 'app-1', ...body } })
      }
      return route.fulfill({ json: [] })
    })

    await page.goto(`${baseUrl}/ranch/zones`)
    await page.getByTestId('map-topbar').waitFor()
    await page.getByTestId('map-zone-label-zone-north').waitFor()

    await checkSandbox(page)

    // 1. Overview count sync (5 loaded zones, never 0) + Visual decoupling
    await page.waitForFunction(() => {
      const btn = document.querySelector('[data-testid="map-overview-drawer-btn"]')
      return btn && btn.textContent?.includes('(5)')
    })
    assert.equal(await page.getByTestId('map-zone-asset-count-zone-north').count(), 0)
    assert.equal(await page.getByTestId('map-zone-device-count-zone-north').count(), 0)
    assert.equal(await page.getByTestId('map-device-dev-cam-1').count(), 0)

    // 2. Navigation controls (>= 40px touch target) & zoom / fit-all
    for (const id of ['map-fullscreen-btn', 'map-basemap-btn', 'map-fit-all-btn', 'map-zoom-in-btn', 'map-zoom-out-btn']) {
      const ctrl = page.getByTestId(id)
      await ctrl.waitFor()
      const ctrlBox = await ctrl.boundingBox()
      assert.ok(ctrlBox && ctrlBox.width >= 40 && ctrlBox.height >= 40, `${id} touch target must be >= 40px, got ${ctrlBox?.width}x${ctrlBox?.height}`)
    }
    await page.getByTestId('map-zoom-in-btn').click()
    await page.getByTestId('map-zoom-out-btn').click()
    await page.getByTestId('map-fit-all-btn').click()

    // 3. Paddock hover visual feedback
    const southPoly = page.getByTestId('map-zone-polygon-zone-south')
    await southPoly.hover({ position: { x: 24, y: 24 } })
    assert.ok(
      await southPoly.evaluate(el => el.classList.contains('is-hovered')),
      'Hovering tactical paddock polygon must apply .is-hovered visual feedback',
    )

    // 4. Blank map click hierarchical dismiss: layer panel first -> then right drawer
    await page.getByTestId('map-zone-label-zone-north').click()
    await page.getByTestId('zone-detail-drawer').waitFor()
    await page.getByTestId('map-basemap-btn').click()
    await page.getByTestId('map-layer-panel').waitFor()

    const gridBg = page.getByTestId('map-grid-background')
    await gridBg.click({ position: { x: 24, y: 120 } })
    await page.getByTestId('map-layer-panel').waitFor({ state: 'hidden' })
    assert.equal(await page.getByTestId('zone-detail-drawer').isVisible(), true, 'First blank click closes layer panel while keeping drawer')

    await gridBg.click({ position: { x: 24, y: 120 } })
    await page.getByTestId('zone-detail-drawer').waitFor({ state: 'hidden' })

    // 5. 72h Transfer Pill In-Place Actions (no bottom locked-route bar, no 2D replay; keep camera session video link)
    await page.getByTestId('map-transfer-arrow-tr-west-1').click()
    assert.equal(await page.getByTestId('map-locked-route').count(), 0, 'Bottom locked-route bar must be removed')
    await page.getByTestId('map-transfer-inline-actions').waitFor()
    assert.equal(await page.getByTestId('map-transfer-replay-btn').count(), 0, '2D map transfer replay button must be removed')
    await page.screenshot({ path: resolve(output, 'ux-01-transfer-inline-pill.png') })

    await page.getByTestId('map-transfer-details-btn').click()
    await page.getByTestId('map-transfer-detail-modal').waitFor()
    assert.equal(await page.getByTestId('transfer-detail-replay-btn').count(), 0, 'Modal transfer replay button must be removed')
    await page.getByTestId('transfer-detail-camera-link').waitFor()
    await page.keyboard.press('Escape')
    await page.getByTestId('map-transfer-detail-modal').waitFor({ state: 'hidden' })

    // Unlock via inline close button
    await page.getByTestId('map-transfer-unlock-btn').click()
    await page.getByTestId('map-transfer-inline-actions').waitFor({ state: 'hidden' })

    // 6. Topbar Search Precision Jump (zone / flock / device)
    const searchInput = page.getByTestId('map-paddock-search-input')
    // 6a. Zone match -> ZoneDetailDrawer
    await searchInput.click()
    await searchInput.fill('South Flat')
    await page.getByTestId('map-search-result-zone-south').click()
    await page.getByTestId('zone-detail-drawer').waitFor()
    await page.keyboard.press('Escape')
    await page.getByTestId('zone-detail-drawer').waitFor({ state: 'hidden' })

    // 6b. Flock match -> Centered ZoneFlocksModal with soft row highlight
    await searchInput.click()
    await searchInput.fill('Breeding Ewes')
    await page.getByTestId('map-search-result-flock-flock-ewes').click()
    const flocksModal = page.getByTestId('zone-flocks-modal')
    await flocksModal.waitFor()
    await page.waitForFunction(() => {
      const el = document.querySelector('[data-testid="zone-flocks-modal"]')
      return el && el.offsetWidth >= 780 && Math.abs(el.getBoundingClientRect().width - el.offsetWidth) < 1
    })
    assert.equal(
      await page.getByTestId('zone-modal-flock-row-flock-ewes').getAttribute('data-highlighted'),
      'true',
      'Searching a flock must highlight its row in ZoneFlocksModal',
    )

    // 7. Centered TransferConfirmModal + WHP Warning + Esc + Ctrl+Enter
    await page.getByTestId('zone-modal-flock-transfer-flock-ewes').click()
    const transferModal = page.getByTestId('map-transfer-confirm-modal')
    await transferModal.waitFor()
    assert.equal(await page.getByTestId('map-transfer-confirm-bar').count(), 0, 'Bottom transfer bar must be removed')
    await page.getByTestId('map-transfer-whp-warning').waitFor()
    await page.screenshot({ path: resolve(output, 'ux-02-transfer-confirm-modal.png') })
    await page.keyboard.press('Escape')
    await transferModal.waitFor({ state: 'hidden' })

    // 6c. Device match -> Auto-enable device layer + ZoneDetailDrawer on devices tab
    await searchInput.click()
    await searchInput.fill('North Gate Counter')
    await page.getByTestId('map-search-result-device-dev-cam-1').click()
    await page.getByTestId('zone-detail-drawer').waitFor()
    await page.getByTestId('zone-tab-devices').waitFor()
    await page.getByTestId('map-device-dev-cam-1').waitFor()

    // 8. Global Esc stack: filter popover first -> then right drawer
    await page.getByTestId('map-filter-btn').click()
    await page.getByTestId('map-filter-popover').waitFor()
    await page.keyboard.press('Escape')
    await page.getByTestId('map-filter-popover').waitFor({ state: 'hidden' })
    assert.equal(await page.getByTestId('zone-detail-drawer').isVisible(), true, 'Esc 1 closes popover, keeps drawer open')
    await page.keyboard.press('Escape')
    await page.getByTestId('zone-detail-drawer').waitFor({ state: 'hidden' })

    // 9. Flock badge drag threshold (10px) + auto-close right drawer + invalid drop gray feedback + valid drop modal
    await page.getByTestId('map-zone-label-zone-north').click()
    await page.getByTestId('zone-detail-drawer').waitFor()
    const northBadge = page.getByTestId('map-flock-bubble-zone-north')
    const nbBox = await northBadge.boundingBox()
    assert.ok(nbBox, 'North flock badge box must exist')

    // 9a. Small 5px jitter (< 10px threshold) must NOT trigger drag; opens flocks modal on click
    await page.mouse.move(nbBox.x + nbBox.width / 2, nbBox.y + nbBox.height / 2)
    await page.mouse.down()
    await page.mouse.move(nbBox.x + nbBox.width / 2 + 5, nbBox.y + nbBox.height / 2, { steps: 2 })
    await page.mouse.up()
    await flocksModal.waitFor()
    assert.equal(await transferModal.count(), 0, '5px jitter must not trigger drag transfer')
    await page.keyboard.press('Escape')
    await flocksModal.waitFor({ state: 'hidden' })

    // 9b. Real drag (> 10px) auto-closes drawer; releasing on blank map shows gray invalid status and cancels cleanly
    await page.getByTestId('map-zone-label-zone-north').click()
    await page.getByTestId('zone-detail-drawer').waitFor()
    const nbBox2 = await northBadge.boundingBox()
    await page.mouse.move(nbBox2.x + nbBox2.width / 2, nbBox2.y + nbBox2.height / 2)
    await page.mouse.down()
    await page.mouse.move(260, 140, { steps: 8 })
    await page.getByTestId('zone-detail-drawer').waitFor({ state: 'hidden' })
    const ghost = page.getByTestId('map-drag-ghost')
    await ghost.waitFor()
    assert.equal(await ghost.getAttribute('data-drop-status'), 'empty', 'Blank drop area must display invalid empty drop status')
    await page.mouse.up()
    await ghost.waitFor({ state: 'hidden' })
    assert.equal(await transferModal.count(), 0, 'Releasing over blank map must cancel without opening transfer modal')

    // 9c. Valid drag onto South Flat highlights target & opens TransferConfirmModal -> Ctrl+Enter submits
    const southBox = await southPoly.boundingBox()
    const nbBox3 = await northBadge.boundingBox()
    assert.ok(southBox && nbBox3)
    await page.mouse.move(nbBox3.x + nbBox3.width / 2, nbBox3.y + nbBox3.height / 2)
    await page.mouse.down()
    await page.mouse.move(southBox.x + southBox.width / 2, southBox.y + southBox.height / 2, { steps: 10 })
    await ghost.waitFor()
    assert.equal(await ghost.getAttribute('data-drop-status'), 'target', 'Hovering valid target paddock must highlight target status')
    await page.mouse.up()
    await transferModal.waitFor()
    await fillInputByTestId(transferModal, 'map-transfer-notes-input', 'Dragged via map')
    await page.keyboard.press('Control+Enter')
    await transferModal.waitFor({ state: 'hidden' })
    assert.equal(postedTransfers.length, 1, 'Ctrl+Enter inside TransferConfirmModal must submit transfer')

    // 10. Edit mode: Save disabled tooltip priority, Esc undo unclosed vertex, midpoint + insert, Delete/right-click delete, auto-area, save exit
    await page.getByTestId('map-edit-mode-btn').click()
    await page.getByTestId('zone-edit-dock').waitFor()
    assert.equal(await page.getByTestId('zone-name-input').inputValue(), '')

    // 10a. Save disabled tooltip priority #1: missing name
    const saveWrap = page.getByTestId('zone-save-btn-wrap')
    await saveWrap.hover()
    const tip = page.getByTestId('zone-save-disabled-tooltip')
    await tip.waitFor()
    assert.match(await tip.innerText(), /分区名称/)

    // Fill name -> draw 2 points -> Save disabled tooltip priority #2: >= 3 vertices
    await fillInputByTestId(page.getByTestId('zone-edit-dock'), 'zone-name-input', 'East Ridge')
    const box = await gridBg.boundingBox()
    assert.ok(box)
    const pts = [
      { x: Math.floor(box.width * 0.25), y: Math.floor(box.height * 0.28) },
      { x: Math.floor(box.width * 0.65), y: Math.floor(box.height * 0.28) },
      { x: Math.floor(box.width * 0.45), y: Math.floor(box.height * 0.66) },
    ]
    await gridBg.click({ position: pts[0] })
    await page.getByTestId('map-vertex-0').waitFor()
    await gridBg.click({ position: pts[1] })
    await page.getByTestId('map-vertex-1').waitFor()
    await saveWrap.hover()
    assert.match(await tip.innerText(), /三个点/)

    // Esc on unclosed drawing undoes last vertex (2 -> 1)
    await page.keyboard.press('Escape')
    await page.getByTestId('map-vertex-1').waitFor({ state: 'hidden' })
    assert.equal(await page.getByTestId('map-vertex-0').count(), 1)

    // Re-add 2nd & 3rd point -> auto-area fills -> close by clicking vertex 0
    await gridBg.click({ position: pts[1] })
    await page.getByTestId('map-vertex-1').waitFor()
    await gridBg.click({ position: pts[2] })
    await page.getByTestId('map-vertex-2').waitFor()
    const autoAreaStr = await page.getByTestId('zone-area-input').inputValue()
    const autoAreaNum = Number(autoAreaStr)
    assert.ok(Number.isFinite(autoAreaNum) && autoAreaNum > 0)
    await page.getByTestId('map-vertex-0').click()
    await page.getByTestId('zone-edit-closed-badge').waitFor()

    // 10b. Edge midpoint + handle inserts 4th vertex -> click vertex & Delete removes it -> right-click 3rd vertex smoothly reopens
    await page.getByTestId('map-edge-midpoint-0').waitFor()
    await page.screenshot({ path: resolve(output, 'ux-03-edit-midpoints.png') })
    await page.getByTestId('map-edge-midpoint-0').click()
    await page.getByTestId('map-vertex-3').waitFor()

    // Select vertex 3 and delete with keyboard Delete
    await page.getByTestId('map-vertex-3').click()
    await page.keyboard.press('Delete')
    await page.getByTestId('map-vertex-3').waitFor({ state: 'hidden' })

    // Right-click vertex 2 on closed 3-point polygon -> smoothly reopens to 2 points
    await page.getByTestId('map-vertex-2').click({ button: 'right' })
    await page.getByTestId('map-vertex-2').waitFor({ state: 'hidden' })
    await page.getByTestId('zone-edit-closed-badge').waitFor({ state: 'hidden' })
    assert.equal(await page.getByTestId('zone-area-input').inputValue(), '', 'Area resets when reopened below 3 points')

    // Re-add 3rd point and save -> auto-exits edit mode, overview count becomes (6)
    await gridBg.click({ position: pts[2] })
    await page.getByTestId('map-vertex-2').waitFor()
    await page.getByTestId('zone-save-btn').click()
    await page.getByTestId('zone-edit-dock').waitFor({ state: 'hidden' })
    assert.equal(createdPayloads.length, 1)
    await page.waitForFunction(() => {
      const btn = document.querySelector('[data-testid="map-overview-drawer-btn"]')
      return btn && btn.textContent?.includes('(6)')
    })

    // 10c. Self-intersection save disabled tooltip priority #3 + Esc clean exit on empty canvas
    await page.getByTestId('map-edit-mode-btn').click()
    await page.getByTestId('zone-edit-dock').waitFor()
    await fillInputByTestId(page.getByTestId('zone-edit-dock'), 'zone-name-input', 'Crossed')
    const bowtie = [
      { x: Math.floor(box.width * 0.25), y: Math.floor(box.height * 0.28) },
      { x: Math.floor(box.width * 0.65), y: Math.floor(box.height * 0.68) },
      { x: Math.floor(box.width * 0.65), y: Math.floor(box.height * 0.28) },
      { x: Math.floor(box.width * 0.25), y: Math.floor(box.height * 0.68) },
    ]
    for (let i = 0; i < bowtie.length; i++) {
      await gridBg.click({ position: bowtie[i] })
      await page.getByTestId(`map-vertex-${i}`).waitFor()
    }
    await saveWrap.hover()
    assert.match(await tip.innerText(), /自交/)
    await page.getByTestId('zone-edit-clearBoundary-btn').click()
    await fillInputByTestId(page.getByTestId('zone-edit-dock'), 'zone-name-input', '')
    // Empty clean edit canvas -> Esc exits edit mode cleanly
    await page.keyboard.press('Escape')
    await page.getByTestId('zone-edit-dock').waitFor({ state: 'hidden' })

    // 11. iPad landscape (1024x768) touch target check
    await page.setViewportSize({ width: 1024, height: 768 })
    const ipadBadge = await page.getByTestId('map-flock-bubble-zone-north').boundingBox()
    assert.ok(ipadBadge && ipadBadge.height >= 40, `iPad flock badge height must be >= 40px, got ${ipadBadge?.height}`)
    const ipadZoom = await page.getByTestId('map-zoom-in-btn').boundingBox()
    assert.ok(ipadZoom && ipadZoom.width >= 44 && ipadZoom.height >= 44, `iPad zoom button must be >= 44px, got ${ipadZoom?.width}x${ipadZoom?.height}`)

    assert.deepEqual(pageErrors, [], `Unexpected page errors: ${pageErrors.join('; ')}`)
    console.log('PASS: 2D + 3D map regression, desktop, iPad landscape and WebGL fallback')
  } catch (err) {
    const visibleAlerts = await browser.contexts().flatMap(c => c.pages())[0]?.locator('[role="alert"]:visible').allTextContents().catch(() => [])
    console.error('Visible alerts:', visibleAlerts)
    console.error('Recent API statuses:', apiStatuses.slice(-12))
    await browser.contexts()[0]?.pages()[0]?.screenshot({path:resolve(output,'map-failure.png')}).catch(()=>{})
    throw err
  } finally {
    await browser.close()
    await vite.close()
  }
}

run().catch(err => {
  console.error(err)
  process.exitCode = 1
})
