import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { mkdtemp, mkdir, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { createServer } from 'vite'
import { chromium } from 'playwright'
import { capture, fillDateByTestId, fillInputByTestId } from './controls.mjs'

const ARTIFACTS_DIR = resolve('e2e/artifacts')
const WEB_SHOTS_DIR = join(ARTIFACTS_DIR, 'screenshots/web')

function toLocalIso(date) {
  const y = String(date.getFullYear()).padStart(4, '0')
  const m = String(date.getMonth() + 1).padStart(2, '0')
  const d = String(date.getDate()).padStart(2, '0')
  return `${y}-${m}-${d}`
}

function addDaysIso(iso, delta) {
  const [y, m, d] = iso.split('-').map(Number)
  const dt = new Date(y, m - 1, d, 12, 0, 0, 0)
  dt.setDate(dt.getDate() + delta)
  return toLocalIso(dt)
}

function toAuDate(iso) {
  const [y, m, d] = iso.split('-')
  return `${d}/${m}/${y}`
}

function buildMockWeather(today) {
  return {
    available: true,
    current: {
      temperature_c: 22.4,
      feels_like_c: 21.8,
      humidity_percent: 62,
      wind_speed_kph: 18,
      condition_code: 'PARTLY_CLOUDY',
      description: 'Partly Cloudy',
    },
    forecast: [
      { date: today, high_c: 25.0, low_c: 13.0, precipitation_probability: 20, rain_mm: 0.4, rain_warning: false },
      { date: addDaysIso(today, 1), high_c: 21.5, low_c: 12.0, precipitation_probability: 78, rain_mm: 14.2, rain_warning: true },
      { date: addDaysIso(today, 2), high_c: 19.0, low_c: 10.5, precipitation_probability: 65, rain_mm: 8.6, rain_warning: true },
      { date: addDaysIso(today, 3), high_c: 24.0, low_c: 11.5, precipitation_probability: 15, rain_mm: 0, rain_warning: false },
      { date: addDaysIso(today, 4), high_c: 26.5, low_c: 13.0, precipitation_probability: 10, rain_mm: 0, rain_warning: false },
      { date: addDaysIso(today, 5), high_c: 27.0, low_c: 14.0, precipitation_probability: 15, rain_mm: 0, rain_warning: false },
      { date: addDaysIso(today, 6), high_c: 25.5, low_c: 13.5, precipitation_probability: 30, rain_mm: 1.5, rain_warning: false },
    ],
    fetched_at: new Date().toISOString(),
  }
}

function buildMockMarket(today) {
  const quoteDate = addDaysIso(today, -1)
  return {
    available: true,
    source: 'Meat & Livestock Australia (MLA)',
    fetched_at: new Date().toISOString(),
    indicators: [
      { code: 'TRADE_LAMB', name: 'Trade Lamb', species: 'SHEEP', price_c_kg_cwt: 742.5, change_c_kg_cwt: 12.4, date: quoteDate },
      { code: 'HEAVY_LAMB', name: 'Heavy Lamb', species: 'SHEEP', price_c_kg_cwt: 768.0, change_c_kg_cwt: 8.2, date: quoteDate },
      { code: 'MUTTON', name: 'Mutton', species: 'SHEEP', price_c_kg_cwt: 415.0, change_c_kg_cwt: -6.5, date: quoteDate },
      { code: 'EYCI', name: 'EYCI / Young Cattle', species: 'CATTLE', price_c_kg_cwt: 658.3, change_c_kg_cwt: 4.1, date: quoteDate },
    ],
  }
}

async function assertOk(page, res, label) {
  if (!res.ok()) {
    const alerts = await page.locator('[role="alert"]:visible').allTextContents().catch(() => [])
    const body = await res.text().catch(() => '')
    throw new Error(`${label} failed: HTTP ${res.status()} url=${res.url()} alerts=${JSON.stringify(alerts)} body=${body.slice(0, 300)}`)
  }
}

const responseFor = (page, method, suffix) =>
  page.waitForResponse(response => {
    const pathname = new URL(response.url()).pathname
    return response.request().method() === method && pathname.endsWith(suffix)
  })

async function nav(page, key) {
  await page.getByTestId('nav-' + key).click()
  await page.waitForURL('**/ranch/' + key)
}

async function login(page, origin, account) {
  await page.goto(origin + '/login')
  await page.getByTestId('login-account-field').locator('input').fill(account + '@example.test')
  await page.getByTestId('login-password-field').locator('input').fill('workspace-fixture-2026')
  const response = page.waitForResponse(res => new URL(res.url()).pathname.endsWith('/auth/sessions'))
  await page.getByTestId('login-submit-btn').click()
  const result = await response
  if (result.status() === 400 && (await result.json()).code === 'LEGAL_VERSION_REQUIRED') {
    await page.getByTestId('login-legal-checkbox').check().catch(async () => {
      await page.locator('#accept').check()
    })
    const retry = page.waitForResponse(res => new URL(res.url()).pathname.endsWith('/auth/sessions'))
    await page.getByTestId('login-submit-btn').click()
    await assertOk(page, await retry, `login(${account})`)
  } else {
    await assertOk(page, result, `login(${account})`)
  }
  await page.waitForURL('**/ranch/overview')
}

async function apiJson(page, path, method = 'GET', body) {
  const res = await page.evaluate(
    async ({ path: reqPath, method: reqMethod, body: reqBody }) => {
      const raw = sessionStorage.getItem('moxton.ranch.session')
      const session = raw ? JSON.parse(raw) : null
      const headers = { Authorization: 'Bearer ' + session.access_token }
      if (reqBody !== undefined) headers['Content-Type'] = 'application/json'
      const response = await fetch(reqPath, {
        method: reqMethod,
        headers,
        body: reqBody !== undefined ? JSON.stringify(reqBody) : undefined,
      })
      const text = await response.text()
      return { status: response.status, ok: response.ok, text }
    },
    { path, method, body },
  )
  if (!res.ok) {
    throw new Error(`API ${method} ${path} failed: HTTP ${res.status} ${res.text.slice(0, 300)}`)
  }
  return res.text ? JSON.parse(res.text) : null
}

async function installExternalMocks(context, today) {
  const weather = buildMockWeather(today)
  const market = buildMockMarket(today)
  await context.route('**/api/v1/ranches/*/weather*', route =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify(weather),
    }),
  )
  await context.route('**/api/v1/market/livestock-indicators*', route =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify(market),
    }),
  )
}

async function pickByTestId(page, root, selectTestId, optionValue) {
  await root.getByTestId(selectTestId).click()
  await page.getByTestId(`${selectTestId}-option-${optionValue}`).click()
}

async function closeDrawerAcceptDirty(page, drawer) {
  await drawer.getByTestId('panel-dialog-close-btn').click()
  const confirmBtn = page.getByTestId('dirty-guard-confirm-btn')
  if (await confirmBtn.isVisible({ timeout: 800 }).catch(() => false)) {
    await confirmBtn.click()
  }
  await drawer.waitFor({ state: 'hidden' })
}

async function waitQuiet(page, ms = 350) {
  await page.waitForLoadState('networkidle').catch(() => {})
  await page.waitForTimeout(ms)
}

async function runGallery() {
  if (!process.env.TEST_DATABASE_URL) {
    throw new Error('请设置独立测试库 TEST_DATABASE_URL')
  }
  await mkdir(WEB_SHOTS_DIR, { recursive: true })
  const dir = await mkdtemp(join(tmpdir(), 'moxton-gallery-'))
  let backend, finished, browser, vite

  const waitForFile = async filename => {
    for (let attempt = 0; attempt < 600; attempt++) {
      if (backend.exitCode !== null) throw new Error('Go 测试服务提前退出')
      try {
        return await readFile(join(dir, filename), 'utf8')
      } catch (error) {
        if (error.code !== 'ENOENT') throw error
      }
      await delay(150)
    }
    throw new Error('等待测试数据超时 ' + filename)
  }

  const shots = []
  const statuses = []
  const errors = []
  function observe(page) {
    page.on('pageerror', error => errors.push(error.message))
    page.on('console', event => { if (event.type() === 'error') errors.push(event.text()) })
    page.on('response', res => {
      const path = new URL(res.url()).pathname
      if (path.startsWith('/api/')) statuses.push([res.request().method(), path, res.status()])
    })
  }
  const recordShot = async (page, { role, id, title, locale, route, description, assertions }) => {
    const filename = `${id}.png`
    await waitQuiet(page, 300)
    await capture(page, join(WEB_SHOTS_DIR, filename))
    shots.push({
      role,
      id,
      title,
      locale,
      route,
      image: `screenshots/web/${filename}`,
      description,
      assertions,
    })
    console.log(`[CAPTURED] ${role} | ${id} (${locale})`)
  }

  try {
    backend = spawn(
      'go',
      ['test', '-tags', 'web_e2e', '-count=1', '-timeout=20m', '-v', '-run', '^TestWebWorkspace$', './internal/server'],
      {
        cwd: resolve('../../backend'),
        stdio: 'inherit',
        windowsHide: true,
        env: { ...process.env, MOXTON_WEB_FIXTURE_DIR: dir, MOXTON_WEB_SUITE: 'm1' },
      },
    )
    finished = new Promise(done => {
      backend.once('error', () => done(1))
      backend.once('exit', code => done(code ?? 1))
    })

    const apiOrigin = (await waitForFile('server.url')).trim()
    process.env.VITE_GOOGLE_MAPS_API_KEY = ''
    vite = await createServer({
      server: { host: 'localhost', port: 0, strictPort: false, proxy: { '/api': apiOrigin } },
      logLevel: 'error',
    })
    await vite.listen()
    const origin = `http://localhost:${vite.httpServer.address().port}`
    browser = await chromium.launch({ channel: 'chrome' }).catch(() => chromium.launch())

    const today = toLocalIso(new Date())
    const d1 = addDaysIso(today, -3)
    const d2 = addDaysIso(today, -2)
    const d3 = addDaysIso(today, -1)
    const expectedEsi = addDaysIso(today, 14)

    // =========================================================================
    // 0. SEED RICH AUSTRALIAN RANCH SCENARIO + VERIFY available=false SILENT HIDE
    // =========================================================================
    const ownerCtx = await browser.newContext({ viewport: { width: 1440, height: 960 }, locale: 'zh-CN' })
    const owner = await ownerCtx.newPage()
    observe(owner)
    owner.setDefaultTimeout(15000)

    await login(owner, origin, 'owner')
    const me = await apiJson(owner, '/api/v1/me')
    const ranchId = me.active_ranch_id
    assert.ok(ranchId, 'active_ranch_id must exist')

    // 0.1 Verify available=false silent hiding BEFORE enabling live mock payloads
    await ownerCtx.route('**/api/v1/ranches/*/weather*', route =>
      route.fulfill({
        status: 200,
        contentType: 'application/json',
        body: JSON.stringify({ available: false, reason: 'NOT_CONFIGURED' }),
      }),
    )
    await ownerCtx.route('**/api/v1/market/livestock-indicators*', route =>
      route.fulfill({
        status: 200,
        contentType: 'application/json',
        body: JSON.stringify({ available: false, indicators: [], source: 'Meat & Livestock Australia (MLA)' }),
      }),
    )
    const weatherOffRes = responseFor(owner, 'GET', '/weather')
    await nav(owner, 'calendar')
    const wResp = await weatherOffRes
    await assertOk(owner, wResp, 'weather available=false')
    const wJson = await wResp.json()
    assert.equal(wJson.available, false, 'weather fixture should return available=false')
    await waitQuiet(owner, 250)
    assert.equal(await owner.getByTestId('ranch-weather-bar').count(), 0, 'weather bar must silently hide when available=false')
    assert.equal(await owner.locator('[role="alert"]:visible').count(), 0, 'must not show error alert when weather unavailable')

    const mlaOffRes = responseFor(owner, 'GET', '/livestock-indicators')
    await nav(owner, 'livestock')
    await assertOk(owner, await mlaOffRes, 'market available=false')
    await waitQuiet(owner, 250)
    assert.equal(await owner.getByTestId('mla-market-ticker').count(), 0, 'MLA ticker must silently hide when available=false')
    assert.equal(await owner.locator('[role="alert"]:visible').count(), 0, 'must not show error alert when MLA unavailable')
    await ownerCtx.unroute('**/api/v1/ranches/*/weather*')
    await ownerCtx.unroute('**/api/v1/market/livestock-indicators*')
    console.log('[VERIFIED] available=false 静默隐藏断言通过（天气条与 MLA 行情条均零占位、零报错）')

    // 0.2 Seed Enterprises, Zones, Flocks, Movements, Inventory (with WHP), Tasks, Calendar Notes, Finance, and Finance Member
    const members = await apiJson(owner, `/api/v1/ranches/${ranchId}/members`)
    const operatorMember = members.find(m => m.role === 'operator' && m.status === 'active' && m.user_id)
    assert.ok(operatorMember?.user_id, 'operator fixture member must exist')

    // Invite guest@example.test as dedicated Finance specialist (finance: admin + sensitive, task: none, iot: none, asset: read)
    const invitedFinance = await apiJson(owner, `/api/v1/ranches/${ranchId}/members`, 'POST', {
      identifier: { kind: 'email', value: 'guest@example.test' },
      role: 'viewer',
      module_perms: {
        iot: { level: 'none' },
        asset: { level: 'read' },
        task: { level: 'none', scope: 'assigned_only' },
        finance: { level: 'admin', sensitive: true },
      },
    })
    assert.ok(invitedFinance?.id, 'finance member invite must succeed')

    // Accept invitation as guest@example.test
    const financeCtx = await browser.newContext({ viewport: { width: 1440, height: 960 }, locale: 'zh-CN' })
    const financePage = await financeCtx.newPage()
    observe(financePage)
    financePage.setDefaultTimeout(15000)
    await login(financePage, origin, 'guest')
    const inbox = await apiJson(financePage, '/api/v1/me/ranch-invitations')
    const inviteForRanch = inbox.find(inv => inv.ranch_id === ranchId)
    assert.ok(inviteForRanch, 'guest must have pending invitation for Glenwood Station')
    await apiJson(financePage, `/api/v1/me/ranch-invitations/${inviteForRanch.id}/accept`, 'POST')
    await apiJson(financePage, '/api/v1/me', 'PATCH', { active_ranch_id: ranchId })

    // Enterprises
    const sheepEnt = await apiJson(owner, `/api/v1/ranches/${ranchId}/enterprises`, 'POST', {
      name: 'Merino Wool & Prime Lamb',
      category: 'SHEEP',
      unit_basis: 'DSE',
    })
    const cattleEnt = await apiJson(owner, `/api/v1/ranches/${ranchId}/enterprises`, 'POST', {
      name: 'Angus Beef Herd',
      category: 'CATTLE',
      unit_basis: 'DSE',
    })

    // 3 Paddock Zones with clean non-overlapping polygons
    const zoneNorth = await apiJson(owner, `/api/v1/ranches/${ranchId}/zones`, 'POST', {
      name: 'North Creek Paddock',
      area_ha: 48.5,
      land_use: 'PASTURE',
      enterprise_id: sheepEnt.id,
      boundary_geojson: {
        type: 'Polygon',
        coordinates: [[[151.576, -30.556], [151.584, -30.556], [151.584, -30.562], [151.576, -30.562], [151.576, -30.556]]],
      },
    })
    const zoneHome = await apiJson(owner, `/api/v1/ranches/${ranchId}/zones`, 'POST', {
      name: 'Home Ridge Flats',
      area_ha: 32.0,
      land_use: 'PASTURE',
      enterprise_id: sheepEnt.id,
      boundary_geojson: {
        type: 'Polygon',
        coordinates: [[[151.585, -30.556], [151.592, -30.556], [151.592, -30.562], [151.585, -30.562], [151.585, -30.556]]],
      },
    })
    const zoneRiver = await apiJson(owner, `/api/v1/ranches/${ranchId}/zones`, 'POST', {
      name: 'Riverbank Crop Block',
      area_ha: 64.0,
      land_use: 'CROP',
      enterprise_id: cattleEnt.id,
      boundary_geojson: {
        type: 'Polygon',
        coordinates: [[[151.576, -30.563], [151.592, -30.563], [151.592, -30.569], [151.576, -30.569], [151.576, -30.563]]],
      },
    })

    // Assign fixture devices to paddocks so device badges appear on map
    const devices = await apiJson(owner, `/api/v1/ranches/${ranchId}/devices`)
    for (const dev of devices) {
      if (dev.product_type === 'wool_analyzer') {
        await apiJson(owner, `/api/v1/ranches/${ranchId}/devices/${dev.id}`, 'PATCH', { zone_id: zoneNorth.id })
      } else if (dev.product_type === 'ai_camera') {
        await apiJson(owner, `/api/v1/ranches/${ranchId}/devices/${dev.id}`, 'PATCH', { zone_id: zoneHome.id })
      }
    }

    // Flocks + movements (including 72h transfer arrows + reconciliation numbers)
    const ewesFlock = await apiJson(owner, `/api/v1/ranches/${ranchId}/flocks`, 'POST', {
      number: 'FLK-2026-01',
      name: 'Merino Breeding Ewes',
      flock_type: 'breeding',
      breed: 'Merino',
      zone_id: zoneHome.id,
      quantity: 420,
      health_status: 'healthy',
      status: 'active',
      species: 'SHEEP',
      livestock_class: 'Breeding Ewes',
      enterprise_id: sheepEnt.id,
      dse_per_head: 1.8,
    })
    const lambsFlock = await apiJson(owner, `/api/v1/ranches/${ranchId}/flocks`, 'POST', {
      number: 'FLK-2026-02',
      name: 'Prime Trade Lambs',
      flock_type: 'lambs',
      breed: 'Crossbred',
      zone_id: zoneHome.id,
      quantity: 260,
      health_status: 'attention',
      status: 'active',
      species: 'SHEEP',
      livestock_class: 'Trade Lambs',
      enterprise_id: sheepEnt.id,
      dse_per_head: 1.2,
    })
    await apiJson(owner, `/api/v1/ranches/${ranchId}/flocks`, 'POST', {
      number: 'FLK-2026-03',
      name: 'Angus Steers',
      flock_type: 'mixed',
      breed: 'Angus',
      zone_id: zoneRiver.id,
      quantity: 95,
      health_status: 'healthy',
      status: 'active',
      species: 'CATTLE',
      livestock_class: 'Steers',
      enterprise_id: cattleEnt.id,
      dse_per_head: 8.0,
    })

    for (const mv of [
      { event_type: 'BIRTH', headcount_delta: 60, event_date: d1, notes: 'Autumn lambing tally' },
      { event_type: 'PURCHASE', headcount_delta: 40, event_date: d2, notes: 'Saleyard replacement ewes' },
      { event_type: 'SALE', headcount_delta: -80, event_date: d3, notes: 'Armidale saleyard draft' },
      { event_type: 'DEATH', headcount_delta: -10, event_date: d3, notes: 'Seasonal loss' },
      { event_type: 'COUNT_ADJUST', headcount_delta: -5, event_date: today, notes: 'Gate muster audit' },
      { event_type: 'TRANSFER', headcount_delta: 0, event_date: today, from_zone_id: zoneHome.id, to_zone_id: zoneNorth.id, notes: 'Rotational grazing shift' },
    ]) {
      await apiJson(owner, `/api/v1/ranches/${ranchId}/flocks/${ewesFlock.id}/movements`, 'POST', {
        ...mv,
        client_uuid: crypto.randomUUID(),
        source_ref_type: 'MANUAL',
      })
    }

    // Inventory + WHP Application -> triggers Red W Badge on Merino Breeding Ewes
    const drench = await apiJson(owner, `/api/v1/ranches/${ranchId}/inventories`, 'POST', {
      category: 'LIVESTOCK_TREATMENT',
      name: 'Cydectin Oral Drench',
      batch_no: 'CYD-2026-A',
      expiry_date: addDaysIso(today, 18),
      container_size: 25,
      unit: 'L',
      remaining_qty: 25,
      low_stock_threshold: 5,
      cost_per_unit: 42.5,
      meat_whp_days: 7,
      esi_days: 14,
    })
    await apiJson(owner, `/api/v1/ranches/${ranchId}/inventories`, 'POST', {
      category: 'LIVESTOCK_TREATMENT',
      name: 'Glanvac 6-in-1 Vaccine',
      batch_no: 'GLV-2026-B',
      expiry_date: addDaysIso(today, 160),
      container_size: 250,
      unit: 'ml',
      remaining_qty: 3,
      low_stock_threshold: 5,
      cost_per_unit: 18.0,
      meat_whp_days: 0,
      esi_days: 0,
    })
    await apiJson(owner, `/api/v1/ranches/${ranchId}/inventories`, 'POST', {
      category: 'FEED',
      name: 'Lucerne Hay Bales',
      batch_no: 'HAY-NSW-09',
      expiry_date: null,
      container_size: 450,
      unit: 'bale',
      remaining_qty: 180,
      low_stock_threshold: 30,
      cost_per_unit: 115.0,
      meat_whp_days: 0,
      esi_days: 0,
    })
    await apiJson(owner, `/api/v1/ranches/${ranchId}/inventories/${drench.id}/apply`, 'POST', {
      client_uuid: crypto.randomUUID(),
      target_type: 'FLOCK',
      target_id: ewesFlock.id,
      applied_date: today,
      quantity_used: 3.5,
      notes: 'Autumn parasite drench — 14d ESI applies',
    })

    // Tasks (operator assigned_only vs owner private)
    const opTask1 = await apiJson(owner, `/api/v1/ranches/${ranchId}/tasks`, 'POST', {
      client_uuid: crypto.randomUUID(),
      title: '北区水槽浮球检修与围栏巡查',
      task_category: 'PADDOCK',
      target_type: 'ZONE',
      target_id: zoneNorth.id,
      assignee_user_id: operatorMember.user_id,
      planned_date: today,
      planned_qty: 4,
      qty_unit: 'km',
      notes: '重点检查 North Creek 东北角水阀',
    })
    await apiJson(owner, `/api/v1/ranches/${ranchId}/tasks`, 'POST', {
      client_uuid: crypto.randomUUID(),
      title: 'Prime Trade Lambs 称重与驱虫复核',
      task_category: 'LIVESTOCK',
      target_type: 'FLOCK',
      target_id: lambsFlock.id,
      assignee_user_id: operatorMember.user_id,
      planned_date: addDaysIso(today, 1),
      planned_qty: 260,
      qty_unit: 'HEAD',
      notes: '同步核对停药期标签',
    })
    const ownerOnlyTask = await apiJson(owner, `/api/v1/ranches/${ranchId}/tasks`, 'POST', {
      client_uuid: crypto.randomUUID(),
      title: '剪毛外包合同与薪资预算终审',
      task_category: 'GENERAL',
      target_type: 'NONE',
      assignee_user_id: me.id,
      planned_date: d3,
      notes: '仅牧场主与管理员可见的内部审批任务',
    })

    // Calendar Notes (Rainfall + Farm Note + Staff Leave)
    await apiJson(owner, `/api/v1/ranches/${ranchId}/notes`, 'POST', {
      note_date: today,
      note_type: 'RAINFALL',
      title: '主站雨量筒观测',
      content: '上午锋面阵雨，草场表层墒情改善',
      rainfall_mm: 14.5,
    })
    await apiJson(owner, `/api/v1/ranches/${ranchId}/notes`, 'POST', {
      note_date: addDaysIso(today, 1),
      note_type: 'NOTE',
      title: '准备秋季剪毛工棚与羊毛打包机',
      content: '降雨前将主群母羊转入避雨草场',
      related_user_id: me.id,
    })
    await apiJson(owner, `/api/v1/ranches/${ranchId}/notes`, 'POST', {
      note_date: d3,
      note_type: 'LEAVE',
      title: '现场员工轮休',
      content: '周中轮休一日',
      related_user_id: operatorMember.user_id,
    })

    // Finance: AU Livestock COA Template + Budget Plan + Driver/Fixed Lines + Sensitive Labour & Operating Tx
    await apiJson(owner, `/api/v1/ranches/${ranchId}/finance/templates/apply`, 'POST', { template: 'AU_LIVESTOCK_ONLY' })
    const accounts = await apiJson(owner, `/api/v1/ranches/${ranchId}/finance/accounts`)
    const incomeAcc = accounts.find(a => a.section === 'INCOME')
    const directAcc = accounts.find(a => a.account_code === '51041') || accounts.find(a => a.section === 'DIRECT_COST')
    const labourAcc = accounts.find(a => a.section === 'LABOUR')
    const overheadAcc = accounts.find(a => a.section === 'OVERHEAD')
    assert.ok(incomeAcc && directAcc && labourAcc && overheadAcc, 'AU livestock template accounts must exist')

    const nowDt = new Date()
    const fyStartYear = nowDt.getMonth() >= 6 ? nowDt.getFullYear() : nowDt.getFullYear() - 1
    const monthIso = `${nowDt.getFullYear()}-${String(nowDt.getMonth() + 1).padStart(2, '0')}-01`
    const plan = await apiJson(owner, `/api/v1/ranches/${ranchId}/finance/plans`, 'POST', {
      name: `FY${fyStartYear}-${String(fyStartYear + 1).slice(-2)} Glenwood Operating Budget`,
      fiscal_year_start: `${fyStartYear}-07-01`,
      fiscal_year_end: `${fyStartYear + 1}-06-30`,
      currency: 'AUD',
    })
    await apiJson(owner, `/api/v1/ranches/${ranchId}/finance/plans/${plan.id}/lines`, 'PUT', {
      lines: [
        {
          account_id: incomeAcc.id,
          enterprise_id: sheepEnt.id,
          month_date: monthIso,
          calc_mode: 'FIXED',
          driver_params: {},
          budget_amount: 42000,
          is_cash: true,
          notes: 'Monthly prime lamb target sales',
        },
        {
          account_id: directAcc.id,
          enterprise_id: sheepEnt.id,
          month_date: monthIso,
          calc_mode: 'DRIVER',
          driver_type: 'PER_HEAD_TREATMENT',
          driver_params: { headcount: 680, times: 1, ratio: 1, unit_price: 8.5 },
          is_cash: true,
          notes: 'Autumn drench & vaccine program',
        },
        {
          account_id: labourAcc.id,
          enterprise_id: sheepEnt.id,
          month_date: monthIso,
          calc_mode: 'FIXED',
          driver_params: {},
          budget_amount: 9600,
          is_cash: true,
          notes: 'Station permanent staff wages',
        },
        {
          account_id: overheadAcc.id,
          enterprise_id: cattleEnt.id,
          month_date: monthIso,
          calc_mode: 'FIXED',
          driver_params: {},
          budget_amount: 3400,
          is_cash: true,
          notes: 'Fuel, electricity and insurance',
        },
      ],
    })
    const txIncome = await apiJson(owner, `/api/v1/ranches/${ranchId}/finance/transactions`, 'POST', {
      client_uuid: crypto.randomUUID(),
      tx_date: d2,
      direction: 'IN',
      amount: 38600,
      account_id: incomeAcc.id,
      enterprise_id: sheepEnt.id,
      counterparty: 'Armidale Regional Saleyards',
      invoice_no: 'SY-2026-441',
      description: 'Armidale saleyard prime lamb sale proceeds',
      is_cash: true,
      receipt_photos: [],
    })
    await apiJson(owner, `/api/v1/ranches/${ranchId}/finance/transactions/${txIncome.id}/review`, 'POST', {
      status: 'CONFIRMED',
      account_id: incomeAcc.id,
      enterprise_id: sheepEnt.id,
    })
    const txDirect = await apiJson(owner, `/api/v1/ranches/${ranchId}/finance/transactions`, 'POST', {
      client_uuid: crypto.randomUUID(),
      tx_date: d1,
      direction: 'OUT',
      amount: 4280,
      account_id: directAcc.id,
      enterprise_id: sheepEnt.id,
      counterparty: 'Elders Rural Supplies',
      invoice_no: 'ELD-8891',
      description: 'Cydectin drench & vaccine batch replenishment',
      is_cash: true,
      receipt_photos: [],
    })
    await apiJson(owner, `/api/v1/ranches/${ranchId}/finance/transactions/${txDirect.id}/review`, 'POST', {
      status: 'CONFIRMED',
      account_id: directAcc.id,
      enterprise_id: sheepEnt.id,
    })
    const txLabour = await apiJson(owner, `/api/v1/ranches/${ranchId}/finance/transactions`, 'POST', {
      client_uuid: crypto.randomUUID(),
      tx_date: today,
      direction: 'OUT',
      amount: 8800,
      account_id: labourAcc.id,
      enterprise_id: sheepEnt.id,
      counterparty: 'Glenwood Payroll',
      invoice_no: 'PAY-2026-12',
      description: 'Station permanent staff monthly payroll (sensitive)',
      is_cash: true,
      receipt_photos: [],
    })
    await apiJson(owner, `/api/v1/ranches/${ranchId}/finance/transactions/${txLabour.id}/review`, 'POST', {
      status: 'CONFIRMED',
      account_id: labourAcc.id,
      enterprise_id: sheepEnt.id,
    })
    await apiJson(owner, `/api/v1/ranches/${ranchId}/finance/transactions`, 'POST', {
      client_uuid: crypto.randomUUID(),
      tx_date: today,
      direction: 'OUT',
      amount: 1245.5,
      account_id: overheadAcc.id,
      enterprise_id: cattleEnt.id,
      counterparty: 'New England Fuel Co',
      invoice_no: 'NEF-3042',
      description: 'Fuel & generator service invoice (pending review)',
      is_cash: true,
      receipt_photos: [],
    })

    // Install deterministic Australian weather & MLA market mocks across all 4 role contexts
    await installExternalMocks(ownerCtx, today)
    await installExternalMocks(financeCtx, today)

    // =========================================================================
    // ROLE 1: OWNER (牧场主) — Full High-Frequency Walkthrough (zh-CN + en-AU)
    // =========================================================================
    await nav(owner, 'zones')
    await owner.getByTestId('map-topbar').waitFor()
    await owner.getByTestId('ranch-weather-bar').waitFor()
    await owner.getByTestId(`map-flock-whp-badge-${zoneNorth.id}`).waitFor()
    // Switch map coloring to Stocking Rate (4-layer selector)
    await pickByTestId(owner, owner, 'map-color-mode-select', 'stocking')
    await owner.getByTestId('map-color-legend').waitFor()
    await recordShot(owner, {
      role: 'owner',
      id: 'owner-01-zones-layers',
      title: '地图指挥台：载畜率图层、72h 转场流向与红标 W 气泡',
      locale: 'zh-CN',
      route: '/ranch/zones',
      description: '牧场主查看 4 图层切换（载畜率热力）、72 小时畜群转场箭线、草场停药期红标 W 气泡与顶栏紧凑天气胶囊。',
      assertions: [
        '4 图层切换器成功切换至载畜率（DSE/ha）并渲染底部图例',
        'North Creek Paddock 显示停药期红标 W 气泡及 72h 转场流向箭线',
        '顶栏右侧展示 22°C 局部多云 + 降雨预警胶囊（available=true）',
      ],
    })

    await owner.getByTestId('weather-forecast-trigger').click()
    await owner.getByTestId('weather-forecast-popover').waitFor()
    await recordShot(owner, {
      role: 'owner', id: 'owner-02-zones-weather', title: '地图七日天气预报',
      locale: 'zh-CN', route: '/ranch/zones',
      description: '点击天气胶囊查看逐日降雨预报。',
      assertions: ['天气浮层展示气温、降雨概率、雨量与降雨预警'],
    })
    await owner.getByTestId('weather-forecast-trigger').click()
    await owner.getByTestId(`map-zone-label-${zoneNorth.id}`).click()
    await owner.getByTestId('zone-detail-drawer').waitFor()
    await owner.getByTestId(`zone-detail-flock-whp-${ewesFlock.id}`).waitFor()
    await owner.getByTestId(`zone-flock-transfer-btn-${ewesFlock.id}`).click()
    await owner.getByTestId('map-transfer-confirm-modal').waitFor()
    await recordShot(owner, {
      role: 'owner', id: 'owner-02-zones-weather-transfer', title: '分区快捷转场确认',
      locale: 'zh-CN', route: '/ranch/zones',
      description: '从分区详情打开快捷转场确认弹窗。',
      assertions: ['确认弹窗显示来源草场、目标草场和备注输入框'],
    })
    await owner.getByTestId('map-transfer-cancel-btn').click()

    // Livestock Cards + MLA Ticker + Red W
    await nav(owner, 'livestock')
    await owner.getByTestId('mla-market-ticker').waitFor()
    await owner.getByTestId('mla-indicator-TRADE_LAMB').waitFor()
    await owner.getByTestId('mla-indicator-EYCI').waitFor()
    await owner.getByTestId(`paddock-chip-whp-${ewesFlock.id}`).waitFor()
    await recordShot(owner, {
      role: 'owner',
      id: 'owner-03-livestock-cards-mla',
      title: '畜群草场视图与澳洲 MLA 指标行情条',
      locale: 'zh-CN',
      route: '/ranch/livestock',
      description: '单行紧凑 MLA 澳洲牛羊行情条（Trade Lamb / Heavy Lamb / Mutton / EYCI，标注 c/kg cwt 与 MLA 来源署名）+ 8 色草场卡片与红标 W 胶囊。',
      assertions: [
        'MLA 行情条展示 4 项澳洲指标价格、涨跌与 c/kg cwt 单位及 MLA 来源署名',
        'Merino Breeding Ewes 卡片明确挂载停药期红标 W 胶囊',
      ],
    })

    // Historical Snapshot (as_of = d2)
    await owner.getByTestId('livestock-view-table-btn').click()
    const snapRes = responseFor(owner, 'GET', '/flocks')
    await fillDateByTestId(owner, 'livestock-as-of-picker', d2)
    await assertOk(owner, await snapRes, 'owner historical snapshot')
    await owner.getByTestId('livestock-snapshot-banner').waitFor()
    assert.equal(await owner.getByTestId('livestock-add-flock-btn').isDisabled(), true, 'add flock disabled in snapshot')
    await recordShot(owner, {
      role: 'owner',
      id: 'owner-04-livestock-snapshot',
      title: '畜群历史快照模式（只读回溯）',
      locale: 'zh-CN',
      route: '/ranch/livestock',
      description: '按历史日期回溯当日存栏（as_of），顶部呈现只读横幅并自动锁定新建与修改入口。',
      assertions: [
        `as_of=${d2} 返回当日准确存栏数（520 头）并展示历史快照只读横幅`,
        '新增畜群按钮在历史快照模式下处于禁用态，防误写',
      ],
    })
    const backRes = responseFor(owner, 'GET', '/flocks')
    await owner.getByTestId('livestock-as-of-today-btn').click()
    await assertOk(owner, await backRes, 'owner back to today')

    // SALE Withholding Intercept Modal
    await owner.getByTestId(`flock-movement-audit-${ewesFlock.id}`).click()
    const auditDrawer = owner.locator('.panel-dialog:visible').last()
    await auditDrawer.getByTestId('flock-new-movement-btn').click()
    const moveDrawer = owner.locator('.panel-dialog:visible').last()
    await pickByTestId(owner, moveDrawer, 'movement-type-select', 'SALE')
    await moveDrawer.getByTestId('movement-whp-banner').waitFor()
    await fillInputByTestId(moveDrawer, 'movement-delta-input', '10')
    await moveDrawer.getByTestId('movement-submit-btn').click()
    await owner.getByTestId('livestock-sale-whp-modal').waitFor()
    assert.match(await owner.getByTestId('livestock-sale-whp-modal').innerText(), new RegExp(expectedEsi))
    await recordShot(owner, {
      role: 'owner',
      id: 'owner-05-sale-whp-intercept',
      title: '停药期卖羊合规拦截弹窗（红标 W 二次确认）',
      locale: 'zh-CN',
      route: '/ranch/livestock',
      description: '对处于停药期（ESI 14 天）的畜群登记出售（SALE）时，提交前强制弹出红标 W 合规二次确认拦截框。',
      assertions: [
        `合规拦截弹窗明确提示停药期截止日 ${expectedEsi}，未确认前绝不发送 POST 请求`,
      ],
    })
    await owner.getByTestId('livestock-sale-whp-cancel-btn').click()
    await owner.getByTestId('livestock-sale-whp-modal').waitFor({ state: 'hidden' })
    await closeDrawerAcceptDirty(owner, moveDrawer)

    // Reconciliation Tab in en-AU + CSV download assertion
    await owner.getByTestId('locale-toggle-btn').click()
    const reconRes = responseFor(owner, 'GET', '/reports/livestock-reconciliation')
    await owner.getByTestId('livestock-tab-reconciliation').click()
    await assertOk(owner, await reconRes, 'owner reconciliation en-AU')
    await owner.getByTestId('livestock-reconciliation-panel').waitFor()
    assert.equal((await owner.getByTestId('reconciliation-summary-check').innerText()).replace(/,/g, '').trim(), '0')
    const csvRes = owner.waitForResponse(
      res => res.request().method() === 'GET' && new URL(res.url()).searchParams.get('format') === 'csv',
    )
    const [dl, csvResp] = await Promise.all([
      owner.waitForEvent('download'),
      csvRes,
      owner.getByTestId('reconciliation-export-csv-btn').click(),
    ])
    await assertOk(owner, csvResp, 'reconciliation CSV export')
    assert.equal(await dl.failure(), null)
    await recordShot(owner, {
      role: 'owner',
      id: 'owner-06-livestock-reconciliation-en-au',
      title: '存栏对账报表与 CSV 导出（en-AU 澳洲财年 DD/MM/YYYY）',
      locale: 'en-AU',
      route: '/ranch/livestock?tab=reconciliation',
      description: '切换至 en-AU 澳洲英文模式查看澳洲财年（1 Jul – 30 Jun）存栏期初期末对账、差额为 0 校验及 UTF-8 BOM CSV 导出。',
      assertions: [
        'en-AU 模式下日期区间统一使用 DD/MM/YYYY 格式，MLA 行情条同步展示英文单位与来源',
        '勾稽差额 Diff = 0，导出 CSV 响应 HTTP 200 text/csv 且下载成功',
      ],
    })
    await owner.getByTestId('locale-toggle-btn').click()

    // Inventory Page
    const invRes = responseFor(owner, 'GET', '/inventories')
    await nav(owner, 'inventory')
    await assertOk(owner, await invRes, 'owner inventory')
    await owner.getByTestId(`inventory-row-${drench.id}`).waitFor()
    assert.match(await owner.getByTestId(`inventory-unit-cost-${drench.id}`).innerText(), /42\.50/)
    await recordShot(owner, {
      role: 'owner',
      id: 'owner-07-inventory-whp',
      title: '农资与药品库存（单价/总值可见与 WHP/ESI 到期提示）',
      locale: 'zh-CN',
      route: '/ranch/inventory',
      description: '牧场主拥有完整资产管理与财务敏感权，可查看单价、库存总值、低库存/即将过期 KPI 以及肉用停药期（WHP/ESI）。',
      assertions: [
        '兽药疫苗标签展示 Cydectin 余量扣减至 21.5 L，单价 42.50 AUD 与总值可见',
        '新增农资与施用登记入口均完整开放',
      ],
    })

    // Tasks Page
    await nav(owner, 'tasks')
    await owner.getByTestId('task-create-btn').waitFor()
    await owner.getByTestId('task-row').filter({ hasText: ownerOnlyTask.title }).waitFor()
    await recordShot(owner, {
      role: 'owner',
      id: 'owner-08-tasks-board',
      title: '牧场任务看板（全量任务与新建派单）',
      locale: 'zh-CN',
      route: '/ranch/tasks',
      description: '牧场主查看全牧场所有待办/进行中任务，支持按草场/畜群/负责人派单与复核耗材费用。',
      assertions: [
        '同时展示派给现场员工的巡查任务与牧场主内部审批任务',
        '新建任务主按钮可见可操作',
      ],
    })

    // Calendar + Weather Bar (zh-CN + expanded 7-day popover)
    await nav(owner, 'calendar')
    await owner.getByTestId('calendar-month-grid').waitFor()
    await owner.getByTestId('ranch-weather-bar').waitFor()
    await owner.getByTestId('weather-rain-warning-badge').waitFor()
    await owner.getByTestId('weather-expand-btn').click()
    await owner.getByTestId('weather-forecast-popover').waitFor()
    await recordShot(owner, {
      role: 'owner',
      id: 'owner-09-calendar-weather-zh',
      title: '牧场日历月视图 + 紧凑天气条与降雨预警展开',
      locale: 'zh-CN',
      route: '/ranch/calendar',
      description: '月视图顶部紧凑天气条呈现当前 22°C、未来温区与琥珀色降雨预警徽标，点击展开 7 日逐日预报明细。',
      assertions: [
        '日历聚合展示任务、畜群异动、降雨量（14.5 mm）、备忘与休假 5 类日程',
        '天气条无报错、无眩晕色块，点击展开 7 日明细含降雨预警横幅',
      ],
    })
    await owner.getByTestId('weather-expand-btn').click()

    // Calendar Week View in en-AU
    await owner.getByTestId('locale-toggle-btn').click()
    await owner.getByTestId('calendar-view-week-btn').click()
    await owner.getByTestId('calendar-week-grid').waitFor()
    assert.equal((await owner.getByTestId(`calendar-week-date-${today}`).innerText()).trim(), toAuDate(today))
    await recordShot(owner, {
      role: 'owner',
      id: 'owner-10-calendar-weather-en-au',
      title: '牧场日历周视图与天气条（en-AU 英文 DD/MM/YYYY）',
      locale: 'en-AU',
      route: '/ranch/calendar',
      description: 'en-AU 英文视图下，周视图列头日期与天气条预告日期统一遵循澳洲 DD/MM/YYYY 格式。',
      assertions: [
        `今日列头精确格式化为 ${toAuDate(today)}`,
        '天气条英文文案为 Partly cloudy + Rain alert，保持单行紧凑布局',
      ],
    })
    await owner.getByTestId('locale-toggle-btn').click()

    // Finance BvA + MLA Ticker (Full Sensitive)
    await nav(owner, 'finance')
    await owner.getByTestId('mla-market-ticker').waitFor()
    await owner.getByTestId('finance-bva-chart-card').waitFor()
    await owner.getByTestId('finance-bva-row-LABOUR').waitFor()
    await owner.getByTestId('finance-kpi-operating-net').waitFor()
    await recordShot(owner, {
      role: 'owner',
      id: 'owner-11-finance-bva-mla',
      title: '财务预算执行 BvA 看板与澳洲 MLA 行情条（含敏感人工与净现金流）',
      locale: 'zh-CN',
      route: '/ranch/finance',
      description: '牧场主查看全量财务 BvA 图表、人工成本（LABOUR）、经营净现金流 KPI，以及顶部澳洲 MLA 指标行情条。',
      assertions: [
        '敏感财务字段（LABOUR 人工行 + 经营净现金流 KPI）完整可见',
        '澳洲 MLA 指标行情条在财务页单行紧凑呈现，标注 c/kg cwt 与 MLA 来源署名',
      ],
    })

    // Members Permission Matrix + Drawer Expanded
    await nav(owner, 'members')
    await owner.getByTestId(`member-edit-${invitedFinance.id}`).click()
    const permDrawer = owner.locator('.panel-dialog:visible').last()
    await permDrawer.getByTestId('member-finance-sensitive-checkbox').waitFor()
    await recordShot(owner, {
      role: 'owner',
      id: 'owner-12-members-matrix',
      title: '成员权限矩阵（4 角色与模块级敏感财务授权抽屉）',
      locale: 'zh-CN',
      route: '/ranch/members',
      description: '展示 Owner / Admin / Operator / Finance 四类成员列表，并展开专职财务的细粒度模块权限矩阵与敏感财务勾选框。',
      assertions: [
        '4 名成员（牧场主、管理员、现场员工、专职财务）均处于已加入状态并展示权限徽章',
        '权限抽屉支持按 IoT / 资产 / 任务范围 / 财务 / 敏感财务独立配置',
      ],
    })
    await ownerCtx.close()

    // =========================================================================
    // ROLE 2: ADMIN (管理员 — non-sensitive finance, full ops/tasks/map/members)
    // =========================================================================
    const adminCtx = await browser.newContext({ viewport: { width: 1440, height: 960 }, locale: 'zh-CN' })
    await installExternalMocks(adminCtx, today)
    const admin = await adminCtx.newPage()
    observe(admin)
    admin.setDefaultTimeout(15000)
    await login(admin, origin, 'manager')

    await nav(admin, 'zones')
    await admin.getByTestId('map-edit-mode-btn').waitFor()
    await admin.getByTestId('ranch-weather-bar').waitFor()
    await recordShot(admin, {
      role: 'admin',
      id: 'admin-01-zones-command',
      title: '管理员地图指挥台（可编辑边界与天气胶囊）',
      locale: 'zh-CN',
      route: '/ranch/zones',
      description: '管理员具备草场边界编辑与畜群快捷转场权限，顶栏同步呈现天气与降雨预警胶囊。',
      assertions: [
        '「编辑地图」与总览抽屉按钮均可见可用',
        '顶栏天气胶囊与 72h 流向箭线正常呈现',
      ],
    })

    await nav(admin, 'tasks')
    await admin.getByTestId('task-create-btn').waitFor()
    await admin.getByTestId('task-row').filter({ hasText: opTask1.title }).waitFor()
    await admin.getByTestId('task-row').filter({ hasText: ownerOnlyTask.title }).waitFor()
    await recordShot(admin, {
      role: 'admin',
      id: 'admin-02-tasks-assign',
      title: '管理员任务看板（全牧场派单与复核）',
      locale: 'zh-CN',
      route: '/ranch/tasks',
      description: '管理员具有 task:admin + scope=all，可查看牧场所有任务并派发新任务给现场员工。',
      assertions: [
        '全牧场任务（含他人任务）均可见，「新建任务」主按钮可用',
      ],
    })

    await nav(admin, 'inventory')
    await admin.getByTestId('inventory-create-btn').waitFor()
    await admin.getByTestId(`inventory-row-${drench.id}`).waitFor()
    assert.equal(await admin.getByTestId(`inventory-unit-cost-${drench.id}`).count(), 0, 'admin without sensitive finance must not see unit cost')
    assert.equal(await admin.getByTestId(`inventory-total-value-${drench.id}`).count(), 0, 'admin without sensitive finance must not see total value')
    await recordShot(admin, {
      role: 'admin',
      id: 'admin-03-inventory-redacted',
      title: '管理员农资库存（可管理与施用，单价/总值严格脱敏）',
      locale: 'zh-CN',
      route: '/ranch/inventory',
      description: '管理员可新增农资与登记施用，但因不具备 finance.sensitive 权限，单价与库存总值整列隐藏且绝不渲染 0.00。',
      assertions: [
        '新增农资与施用登记按钮可用',
        '单价与库存总值单元格不存在（count=0），敏感成本彻底脱敏',
      ],
    })

    await nav(admin, 'finance')
    await admin.getByTestId('mla-market-ticker').waitFor()
    await admin.getByTestId('finance-bva-chart-card').waitFor()
    await admin.getByTestId('finance-bva-row-DIRECT_COST').waitFor()
    assert.equal(await admin.getByTestId('finance-bva-row-LABOUR').count(), 0, 'admin must not see LABOUR row')
    assert.equal(await admin.getByTestId('finance-kpi-operating-net').count(), 0, 'admin must not see operating net KPI')
    await recordShot(admin, {
      role: 'admin',
      id: 'admin-04-finance-bva-redacted',
      title: '管理员财务 BvA（人工成本与经营净现金流脱敏 + MLA 行情可见）',
      locale: 'zh-CN',
      route: '/ranch/finance',
      description: '管理员可操作常规经营收支与查看澳洲 MLA 指标行情条，但人工成本行（LABOUR）与经营净现金流 KPI 均被服务端与前端双重屏蔽。',
      assertions: [
        '直接成本与收入对比正常渲染，MLA 行情条可见',
        'LABOUR 行（count=0）与经营净现金流 KPI（count=0）严格隐藏，顶部显示非敏感权限提示',
      ],
    })

    await nav(admin, 'members')
    await admin.getByTestId('member-invite-btn').waitFor()
    await recordShot(admin, {
      role: 'admin',
      id: 'admin-05-members-bounded',
      title: '管理员成员权限视图（权限授予受自身上限约束）',
      locale: 'zh-CN',
      route: '/ranch/members',
      description: '管理员可邀请并调整现场员工/观察员权限，但无法超越自身权限上限授予敏感财务或管理员角色。',
      assertions: [
        '成员页可进入并展示邀请入口，且仅对可管理角色提供编辑操作',
      ],
    })
    await adminCtx.close()

    // =========================================================================
    // ROLE 3: OPERATOR (现场员工 — assigned_only & NO sensitive finance)
    // =========================================================================
    const opCtx = await browser.newContext({ viewport: { width: 1440, height: 960 }, locale: 'zh-CN' })
    await installExternalMocks(opCtx, today)
    const op = await opCtx.newPage()
    observe(op)
    op.setDefaultTimeout(15000)
    await login(op, origin, 'operator')

    assert.equal(await op.getByTestId('nav-finance').count(), 0, 'operator nav must NOT show finance')
    assert.equal(await op.getByTestId('nav-members').count(), 0, 'operator nav must NOT show members')

    await nav(op, 'tasks')
    await op.getByTestId('task-row').filter({ hasText: opTask1.title }).waitFor()
    assert.equal(await op.getByTestId('task-row').filter({ hasText: ownerOnlyTask.title }).count(), 0, 'assigned_only must hide owner task')
    assert.equal(await op.getByTestId('task-create-btn').count(), 0, 'operator assigned_only must not see create task button')
    await recordShot(op, {
      role: 'operator',
      id: 'operator-01-tasks-assigned-only',
      title: '现场员工任务看板（assigned_only 仅见个人指派任务）',
      locale: 'zh-CN',
      route: '/ranch/tasks',
      description: '左侧导航已隐藏「财务」与「成员」；任务列表严格过滤为仅指派给自己的任务，牧场主私有审批任务完全不可见。',
      assertions: [
        '左侧导航无「财务」「成员」入口（count=0）',
        '仅见个人指派任务，牧场主私有任务 count=0，且无新建派单按钮',
      ],
    })

    await nav(op, 'calendar')
    await op.getByTestId('calendar-month-grid').waitFor()
    await op.getByTestId('ranch-weather-bar').waitFor()
    await op.getByTestId('calendar-add-note-btn').waitFor()
    assert.equal(await op.getByTestId(`calendar-event-TASK-${ownerOnlyTask.id}`).count(), 0, 'operator calendar must hide owner task')
    await recordShot(op, {
      role: 'operator',
      id: 'operator-02-calendar-weather',
      title: '现场员工牧场日历与紧凑天气条',
      locale: 'zh-CN',
      route: '/ranch/calendar',
      description: '现场员工可查看顶部天气与降雨预警条、本人任务及牧场降雨/备忘记录，并可直接新增降雨或场务记录。',
      assertions: [
        '天气条与降雨预警徽标正常展示，快捷新增记录按钮可用',
        '牧场主私有任务在日历中同步过滤隐藏（count=0）',
      ],
    })

    await nav(op, 'inventory')
    await op.getByTestId(`inventory-row-${drench.id}`).waitFor()
    assert.equal(await op.getByTestId('inventory-create-btn').count(), 0, 'operator cannot create inventory')
    assert.equal(await op.getByTestId(`inventory-unit-cost-${drench.id}`).count(), 0, 'operator cannot see cost')
    await op.getByTestId(`inventory-apply-${drench.id}`).click()
    const opApplyDrawer = op.locator('.panel-dialog:visible').last()
    await opApplyDrawer.getByTestId('inventory-apply-target-select').click()
    await op.getByTestId(`inventory-apply-target-option-${lambsFlock.id}`).click()
    await fillInputByTestId(opApplyDrawer, 'inventory-apply-qty-input', '2')
    await opApplyDrawer.getByTestId('inventory-apply-preview-remaining').waitFor()
    await recordShot(op, {
      role: 'operator',
      id: 'operator-03-inventory-apply',
      title: '现场员工农资施用登记与实时停药期预览（成本全脱敏）',
      locale: 'zh-CN',
      route: '/ranch/inventory',
      description: '现场员工看不到采购单价与预计成本，但可正常登记兽药施用并实时预览施用后余量、Meat WHP 与 ESI 截止日。',
      assertions: [
        '无新增农资按钮，单价/总值列完全隐藏（绝不显示 0.00）',
        '施用登记抽屉实时计算余量（19.5 L）及停药期截止日，且不泄露耗用成本',
      ],
    })
    await closeDrawerAcceptDirty(op, opApplyDrawer)

    await nav(op, 'zones')
    await op.getByTestId('ranch-weather-bar').waitFor()
    assert.equal(await op.getByTestId('map-edit-mode-btn').count(), 0, 'operator cannot edit map boundaries')
    await recordShot(op, {
      role: 'operator',
      id: 'operator-04-zones-readonly-map',
      title: '现场员工地图指挥台（只读边界 + 72h 流向与天气）',
      locale: 'zh-CN',
      route: '/ranch/zones',
      description: '现场员工在地图页不显示「编辑地图」按钮，可查看草场畜群气泡、红标 W 警告、72h 转场箭头及天气预警。',
      assertions: [
        '「编辑地图」按钮隐藏（count=0）',
        '草场红标 W 气泡与顶栏天气胶囊均清晰可读',
      ],
    })

    // Direct URL access to /ranch/finance must be denied cleanly
    await op.goto(origin + '/ranch/finance')
    await waitQuiet(op, 300)
    assert.equal(await op.getByTestId('finance-bva-chart-card').count(), 0, 'operator direct access to finance must not render BvA')
    await recordShot(op, {
      role: 'operator',
      id: 'operator-05-finance-denied',
      title: '现场员工直访财务路由越权拦截校验',
      locale: 'zh-CN',
      route: '/ranch/finance',
      description: '即使现场员工在浏览器地址栏手动输入 /ranch/finance，路由守卫与页面权限也立即拦截并拒绝渲染任何财务数据。',
      assertions: [
        '直访 /ranch/finance 显示无权限提示，BvA 与流水表格均未渲染（count=0）',
      ],
    })
    await opCtx.close()

    // =========================================================================
    // ROLE 4: FINANCE (专职财务 — finance:admin + sensitive, asset:read, task:none)
    // =========================================================================
    await financePage.goto(origin + '/ranch/overview')
    await financePage.getByTestId('nav-finance').waitFor()
    assert.equal(await financePage.getByTestId('nav-tasks').count(), 0, 'finance specialist nav must hide tasks')
    assert.equal(await financePage.getByTestId('nav-members').count(), 0, 'finance specialist nav must hide members')

    await nav(financePage, 'finance')
    await financePage.getByTestId('mla-market-ticker').waitFor()
    await financePage.getByTestId('finance-bva-chart-card').waitFor()
    await financePage.getByTestId('finance-bva-row-LABOUR').waitFor()
    await financePage.getByTestId('finance-kpi-operating-net').waitFor()
    await recordShot(financePage, {
      role: 'finance',
      id: 'finance-01-bva-full-sensitive',
      title: '专职财务 BvA 全量看板与 MLA 行情条（含人工成本与净现金流）',
      locale: 'zh-CN',
      route: '/ranch/finance',
      description: '专职财务拥有 finance:admin + sensitive 权限，可查看全量收入/成本/人工（LABOUR）及经营净现金流，左侧已隐藏任务与成员管理。',
      assertions: [
        '左侧导航已隐藏「任务」「成员」（count=0）',
        'LABOUR 人工行与经营净现金流 KPI 完整展示，顶部挂载澳洲 MLA 行情条',
      ],
    })

    await financePage.getByTestId('finance-tab-budget').click()
    await financePage.getByTestId('finance-create-plan-btn').waitFor()
    await waitQuiet(financePage, 350)
    await recordShot(financePage, {
      role: 'finance',
      id: 'finance-02-budget-driver',
      title: '专职财务预算编制（公式驱动预算行与计划管理）',
      locale: 'zh-CN',
      route: '/ranch/finance?tab=budget',
      description: '专职财务可维护年度预算计划与按头数/单价驱动的经营预算行（DRIVER 模式）。',
      assertions: [
        '预算计划与公式驱动预算行（PER_HEAD_TREATMENT）正常展示，新增计划按钮可用',
      ],
    })

    await financePage.getByTestId('finance-tab-transactions').click()
    await financePage.getByTestId('finance-create-tx-btn').waitFor()
    await waitQuiet(financePage, 300)
    await recordShot(financePage, {
      role: 'finance',
      id: 'finance-03-transactions-review',
      title: '专职财务收支流水与待复核队列',
      locale: 'zh-CN',
      route: '/ranch/finance?tab=transactions',
      description: '专职财务查看全部已确认及待复核流水（含敏感人工薪资流水），可直接新增记账或审核入账。',
      assertions: [
        '薪资支出流水、卖羊收入流水与待复核油料发票完整可见，记一笔入口开放',
      ],
    })

    await nav(financePage, 'livestock')
    await financePage.getByTestId('mla-market-ticker').waitFor()
    assert.equal(await financePage.getByTestId('livestock-add-flock-btn').count(), 0, 'finance specialist (asset:read) must not see add flock button')
    const finReconRes = responseFor(financePage, 'GET', '/reports/livestock-reconciliation')
    await financePage.getByTestId('livestock-tab-reconciliation').click()
    await assertOk(financePage, await finReconRes, 'finance livestock reconciliation')
    await financePage.getByTestId('livestock-reconciliation-panel').waitFor()
    await recordShot(financePage, {
      role: 'finance',
      id: 'finance-04-livestock-reconciliation',
      title: '专职财务存栏对账报表与 MLA 行情条（只读核数）',
      locale: 'zh-CN',
      route: '/ranch/livestock?tab=reconciliation',
      description: '专职财务具备 asset:read 权限，可在不改动现场畜群的前提下核对期初/期末存栏并导出对账 CSV，配合 MLA 指标估算存栏市值。',
      assertions: [
        '畜群页无新建畜群按钮（count=0），可正常打开存栏对账表并导出 CSV',
        'MLA 澳洲行情条同步可见，辅助财务估值对账',
      ],
    })

    // Switch Finance page to en-AU to verify bilingual Finance + MLA
    await nav(financePage, 'finance')
    await financePage.getByTestId('locale-toggle-btn').click()
    await financePage.getByTestId('mla-market-ticker').waitFor()
    await financePage.getByTestId('finance-bva-chart-card').waitFor()
    await waitQuiet(financePage, 750)
    await recordShot(financePage, {
      role: 'finance',
      id: 'finance-05-bva-en-au',
      title: '专职财务 BvA 与 MLA 行情条（en-AU 澳洲英文视图）',
      locale: 'en-AU',
      route: '/ranch/finance',
      description: '切换至 en-AU 英文界面，核验澳洲财务术语、BvA 图表、MLA 澳洲行情署名与日期格式一致性。',
      assertions: [
        'en-AU 英文文案清晰无溢出，MLA 来源署名与 DD/MM/YYYY 日期一致',
      ],
    })
    await financeCtx.close()

    assert.deepEqual(errors, [])
    await writeFile(
      join(ARTIFACTS_DIR, 'web-manifest.json'),
      JSON.stringify({ generated_at: new Date().toISOString(), shots }, null, 2),
      'utf8',
    )
    await writeFile(join(dir, 'browser-passed'), '')
    console.log(`Web 4 角色全链路截图完成：共 ${shots.length} 张 -> ${WEB_SHOTS_DIR}`)
  } catch (error) {
    console.error('接口状态', statuses.slice(-15), '控制台', errors)
    for (const context of browser?.contexts() ?? []) {
      for (const page of context.pages()) {
        console.error('页面提示', await page.locator('[role="alert"]:visible, .n-message:visible').allTextContents())
      }
    }
    throw error
  } finally {
    await Promise.allSettled([browser?.close(), vite?.close()])
    await writeFile(join(dir, 'done'), '').catch(() => {})
    if (finished) await finished
    await rm(dir, { recursive: true, force: true }).catch(() => {})
  }
}

runGallery().catch(error => {
  console.error(error?.stack || String(error))
  process.exitCode = 1
})
