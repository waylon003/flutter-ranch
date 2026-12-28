import assert from 'node:assert/strict'
import { mkdir } from 'node:fs/promises'
import { resolve } from 'node:path'
import { createServer } from 'vite'
import { chromium } from 'playwright'
import { fillInputByTestId } from './controls.mjs'

const output = resolve('output/playwright')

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
    }
  }

  return {
    ranchId,
    today,
    fiveDaysAgo,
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

async function run() {
  await mkdir(output, { recursive: true })
  process.env.VITE_GOOGLE_MAPS_API_KEY = ''
  const vite = await createServer({
    server: { host: '127.0.0.1', port: 0, strictPort: false },
    logLevel: 'error',
  })
  await vite.listen()
  const baseUrl = `http://127.0.0.1:${vite.httpServer.address().port}`
  const browser = await chromium.launch({ channel: 'chrome' })
  const apiStatuses = []

  try {
    const fixture = makeFixture()
    const createdPayloads = []
    const appliedTreatments = []
    const pageErrors = []

    const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, locale: 'zh-CN' })
    page.setDefaultTimeout(10000)
    page.on('pageerror', err => pageErrors.push(err.message))
    page.on('response', res => {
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
                longitude: 149.124,
                latitude: -35.28,
              },
              role: 'owner',
            },
          ],
        })
      }
      if (pathname.endsWith('/me/ranch-invitations')) return route.fulfill({ json: [] })
      if (pathname.endsWith('/weather')) return route.fulfill({ json: { available: false } })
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

    // 1. Overview count sync (5 loaded zones, never 0)
    const overviewBtn = page.getByTestId('map-overview-drawer-btn')
    await page.waitForFunction(() => {
      const btn = document.querySelector('[data-testid="map-overview-drawer-btn"]')
      return btn && btn.textContent?.includes('(5)')
    })
    assert.match(await overviewBtn.innerText(), /\(5\)/, 'Overview button must display (5) for 5 loaded zones')

    // 2. Map visual decoupling: ground-stroked zone label, standalone flock badge, no default asset/device noise
    const zoneLabelBg = await page.getByTestId('map-zone-label-zone-north').evaluate(el => getComputedStyle(el).backgroundColor)
    assert.equal(zoneLabelBg, 'rgba(0, 0, 0, 0)', 'Zone label must be background-free ground stroked text')
    await page.getByTestId('map-rest-zone-south').waitFor()
    await page.getByTestId('map-flock-bubble-zone-north').waitFor()
    await page.getByTestId('map-flock-whp-badge-zone-north').waitFor()
    assert.equal(await page.getByTestId('map-zone-asset-count-zone-north').count(), 0, 'Fixed asset badges must not render on default map')
    assert.equal(await page.getByTestId('map-zone-device-count-zone-north').count(), 0, 'Device counts must not be fused into paddock labels')
    assert.equal(await page.getByTestId('map-device-dev-cam-1').count(), 0, 'Device pins stay hidden until device layer toggle is enabled')

    // Toggle Device layer ON -> independent device pin renders
    await page.getByTestId('map-basemap-btn').click()
    await page.getByTestId('map-device-layer').click()
    await page.getByTestId('map-device-dev-cam-1').waitFor()
    await page.screenshot({ path: resolve(output, 'regression-map-decoupled.png') })

    // Turn device layer back OFF
    await page.getByTestId('map-basemap-btn').click()
    await page.getByTestId('map-device-layer').click()
    await page.getByTestId('map-device-dev-cam-1').waitFor({ state: 'hidden' })

    // 3. Click zone ground label -> lightweight 4-tab ZoneDetailDrawer
    await page.getByTestId('map-zone-label-zone-north').click()
    await page.getByTestId('zone-detail-drawer').waitFor()
    await page.getByTestId('zone-detail-metrics-strip').waitFor()
    await page.getByTestId('zone-tab-btn-flocks').waitFor()
    await page.getByTestId('zone-tab-btn-devices').click()
    await page.getByTestId('zone-detail-device-dev-cam-1').waitFor()
    await page.getByTestId('zone-tab-btn-assets').click()
    await page.getByTestId('zone-detail-asset-asset-shed-1').waitFor()
    await page.getByTestId('zone-activity-tab').click()
    await page.getByTestId('zone-tab-activity').waitFor()
    await page.getByTestId('zone-tab-btn-flocks').click()
    await page.screenshot({ path: resolve(output, 'regression-zone-drawer.png') })

    // 4. Click "Expand wide table" -> centered AgriWebb modal
    await page.getByTestId('zone-expand-flock-table-btn').click()
    const modal = page.getByTestId('zone-flocks-modal')
    await modal.waitFor()
    await page.waitForFunction(() => {
      const el = document.querySelector('[data-testid="zone-flocks-modal"]')
      return el && el.offsetWidth >= 780 && Math.abs(el.getBoundingClientRect().width - el.offsetWidth) < 1
    })
    const modalBox = await modal.boundingBox()
    assert.ok(modalBox && modalBox.width >= 780 && modalBox.width <= 960, `Wide modal width should be 780-960px, got ${modalBox?.width}`)
    await page.getByTestId('zone-modal-flock-row-flock-ewes').waitFor()
    await page.getByTestId('zone-modal-flock-whp-flock-ewes').waitFor()
    await page.screenshot({ path: resolve(output, 'regression-flocks-modal.png') })

    // Quick treatment action inside wide modal
    await page.getByTestId('zone-modal-flock-treat-flock-ewes').click()
    await page.getByTestId('zone-quick-treatment-drawer').waitFor()
    await fillInputByTestId(page.getByTestId('zone-quick-treatment-drawer'), 'quick-treatment-qty-input', '50')
    await page.getByTestId('quick-treatment-submit-btn').click()
    await page.getByTestId('zone-quick-treatment-drawer').waitFor({ state: 'hidden' })
    assert.equal(appliedTreatments.length, 1, 'Quick treatment should submit /inventories/:id/apply')
    await page.getByTestId('zone-flocks-modal-close-btn').click()
    await modal.waitFor({ state: 'hidden' })

    // Click standalone flock badge directly on map -> opens wide modal directly
    await page.getByTestId('map-flock-bubble-zone-north').click()
    await modal.waitFor()
    await page.getByTestId('zone-flocks-modal-close-btn').click()
    await modal.waitFor({ state: 'hidden' })

    // 5. Existing zone edit from drawer -> Cancel exits edit mode cleanly (no stuck loop)
    await page.getByTestId('map-zone-label-zone-north').click()
    await page.getByTestId('zone-detail-edit-map-btn').click()
    await page.getByTestId('zone-edit-dock').waitFor()
    assert.equal(await page.getByTestId('zone-name-input').inputValue(), 'North Creek')
    await page.getByTestId('zone-edit-cancel-btn').click()
    await page.getByTestId('zone-edit-dock').waitFor({ state: 'hidden' })
    await page.getByTestId('map-overview-drawer-btn').waitFor()

    // 6. Topbar "Edit Map" -> defaults to blank NEW zone -> draw 3 points auto-fills area -> undo/redo -> Save auto-exits edit mode
    await page.getByTestId('map-edit-mode-btn').click()
    await page.getByTestId('zone-edit-dock').waitFor()
    assert.equal(await page.getByTestId('zone-name-input').inputValue(), '', 'Topbar edit entry must start in blank new-zone state')
    assert.equal(await page.getByTestId('zone-area-input').inputValue(), '', 'New zone area input starts blank')

    // Verify slim area pill has ha & ac only (no 亩 or m²)
    const emptyAreaPill = await page.getByTestId('zone-area-pill').innerText()
    assert.match(emptyAreaPill, /ha[\s\S]*ac/)
    assert.doesNotMatch(emptyAreaPill, /亩|m²/)

    // Verify secondary attributes tucked into "More attributes" popover
    assert.equal(await page.getByTestId('zone-land-use-select').count(), 0, 'Land use select should be collapsed inside More attributes popover')
    await page.getByTestId('zone-more-attrs-btn').click()
    await page.getByTestId('zone-more-attrs-popover').waitFor()
    await page.getByTestId('zone-land-use-select').waitFor()
    await page.getByTestId('zone-more-attrs-btn').click()

    // Draw 3 points on map grid -> area auto-fills to 2 decimals
    const gridBg = page.getByTestId('map-grid-background')
    const box = await gridBg.boundingBox()
    assert.ok(box, 'Map grid bounding box must exist')
    const pts = [
      { x: Math.floor(box.width * 0.25), y: Math.floor(box.height * 0.28) },
      { x: Math.floor(box.width * 0.65), y: Math.floor(box.height * 0.28) },
      { x: Math.floor(box.width * 0.45), y: Math.floor(box.height * 0.66) },
    ]
    for (let i = 0; i < pts.length; i++) {
      await gridBg.click({ position: pts[i] })
      await page.getByTestId(`map-vertex-${i}`).waitFor()
    }
    const autoAreaStr = await page.getByTestId('zone-area-input').inputValue()
    const autoAreaNum = Number(autoAreaStr)
    assert.ok(Number.isFinite(autoAreaNum) && autoAreaNum > 0, `Auto-filled area must be positive, got "${autoAreaStr}"`)
    assert.equal(Math.round(autoAreaNum * 100) / 100, autoAreaNum, `Auto-filled area must have <= 2 decimals, got ${autoAreaStr}`)

    // Undo to 2 points -> area resets to blank; Redo to 3 points -> area auto-fills again
    await page.getByTestId('zone-edit-undo-btn').click()
    assert.equal(await page.getByTestId('zone-area-input').inputValue(), '', 'Area must reset to blank when vertices < 3')
    await page.getByTestId('zone-edit-redo-btn').click()
    assert.equal(await page.getByTestId('zone-area-input').inputValue(), autoAreaStr, 'Redo to 3 points must restore auto-filled area')

    // Manual override respected until vertices cleared
    await fillInputByTestId(page.getByTestId('zone-edit-dock'), 'zone-area-input', '88.88')
    await page.getByTestId('zone-edit-undo-btn').click()
    assert.equal(await page.getByTestId('zone-area-input').inputValue(), '88.88', 'Manual area override must not be overwritten by undo')
    await page.getByTestId('zone-edit-clearBoundary-btn').click()
    assert.equal(await page.getByTestId('zone-area-input').inputValue(), '', 'Clearing boundary resets manual flag and empties area')
    for (let i = 0; i < pts.length; i++) {
      await gridBg.click({ position: pts[i] })
      await page.getByTestId(`map-vertex-${i}`).waitFor()
    }
    assert.equal(await page.getByTestId('zone-area-input').inputValue(), autoAreaStr, 'Re-drawing 3 points after clear auto-fills area again')

    // Close polygon by clicking first vertex -> closed hint appears
    await page.getByTestId('map-vertex-0').click()
    await page.getByTestId('zone-edit-closed-badge').waitFor()
    await page.screenshot({ path: resolve(output, 'regression-edit-dock.png') })

    // Save new zone -> POSTs area_ha & auto-exits edit mode -> overview count becomes (6)
    await fillInputByTestId(page.getByTestId('zone-edit-dock'), 'zone-name-input', 'East Ridge')
    await page.getByTestId('zone-save-btn').click()
    await page.getByTestId('zone-edit-dock').waitFor({ state: 'hidden' })
    assert.equal(createdPayloads.length, 1, 'Save must POST new zone')
    assert.equal(createdPayloads[0].area_ha, autoAreaNum, 'POST payload must include auto-filled area_ha')
    assert.equal(createdPayloads[0].boundary_geojson.coordinates[0].length, 4, 'Closed GeoJSON triangle must have 4 coords')
    await page.waitForFunction(() => {
      const btn = document.querySelector('[data-testid="map-overview-drawer-btn"]')
      return btn && btn.textContent?.includes('(6)')
    })

    // 7. Enter new-zone edit mode and immediately Cancel -> exits cleanly
    await page.getByTestId('map-edit-mode-btn').click()
    await page.getByTestId('zone-edit-dock').waitFor()
    await page.getByTestId('zone-edit-cancel-btn').click()
    await page.getByTestId('zone-edit-dock').waitFor({ state: 'hidden' })

    // 8. Tablet (iPad landscape 1024x768) sanity check on flock badge touch target >= 40px
    await page.setViewportSize({ width: 1024, height: 768 })
    await page.getByTestId('map-flock-bubble-zone-north').waitFor()
    const badgeBox = await page.getByTestId('map-flock-bubble-zone-north').boundingBox()
    assert.ok(badgeBox && badgeBox.height >= 40, `Tablet flock badge height must be >= 40px, got ${badgeBox?.height}`)
    await page.screenshot({ path: resolve(output, 'regression-ipad-map.png') })

    assert.deepEqual(pageErrors, [], `Unexpected page errors: ${pageErrors.join('; ')}`)
    console.log('PASS: Web map visual decoupling, AgriWebb wide modal, 4-tab drawer, auto-fill area, save/cancel exit, and iPad touch targets verified!')
  } catch (err) {
    const visibleAlerts = await browser.contexts().flatMap(c => c.pages())[0]?.locator('[role="alert"]:visible').allTextContents().catch(() => [])
    console.error('Visible alerts:', visibleAlerts)
    console.error('Recent API statuses:', apiStatuses.slice(-12))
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
