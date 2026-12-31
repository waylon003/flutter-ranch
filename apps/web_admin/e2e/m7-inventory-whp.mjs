import assert from 'node:assert/strict'
import { join } from 'node:path'
import { capture, fillDateByTestId, fillInputByTestId } from './controls.mjs'

const origin = () => process.env.MOXTON_WEB_ORIGIN || 'http://localhost:5173'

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

const nav = async (page, key) => {
  await page.getByTestId('nav-' + key).click()
  await page.waitForURL('**/ranch/' + key)
}

const responseFor = (page, method, suffix) =>
  page.waitForResponse(response => {
    const pathname = new URL(response.url()).pathname
    return response.request().method() === method && pathname.endsWith(suffix)
  })

async function assertStatus(page, res, expected, label) {
  if (res.status() !== expected) {
    const alerts = await page.locator('[role="alert"]:visible').allTextContents().catch(() => [])
    const body = await res.text().catch(() => '')
    throw new Error(`${label} expected HTTP ${expected}, got HTTP ${res.status()} url=${res.url()} alerts=${JSON.stringify(alerts)} body=${body.slice(0, 300)}`)
  }
}

async function assertOk(page, res, label) {
  if (!res.ok()) {
    const alerts = await page.locator('[role="alert"]:visible').allTextContents().catch(() => [])
    const body = await res.text().catch(() => '')
    throw new Error(`${label} failed: HTTP ${res.status()} url=${res.url()} alerts=${JSON.stringify(alerts)} body=${body.slice(0, 300)}`)
  }
}

async function pickByTestId(page, root, selectTestId, optionValue) {
  await root.getByTestId(selectTestId).click()
  await page.getByTestId(`${selectTestId}-option-${optionValue}`).click()
}

const recentApi = new WeakMap()

async function login(page, account) {
  const recent = []
  page.on('response', res => {
    const path = new URL(res.url()).pathname
    if (!path.startsWith('/api/')) return
    recent.push(`${res.request().method()} ${path} HTTP ${res.status()}`)
    if (recent.length > 12) recent.shift()
  })
  recentApi.set(page, recent)
  await page.goto(origin() + '/login')
  await page.getByTestId('login-account-field').locator('input').fill(account + '@example.test')
  await page.getByTestId('login-password-field').locator('input').fill('workspace-fixture-2026')
  const response = page.waitForResponse(res => new URL(res.url()).pathname.endsWith('/auth/sessions'))
  await page.getByTestId('login-submit-btn').click()
  const result = await response
  if (result.status() === 400 && (await result.json()).code === 'LEGAL_VERSION_REQUIRED') {
    await page.getByTestId('login-legal-accept').check()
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

export async function checkM7InventoryWhp({ browser, output }) {
  try {
    await runInventoryChecks(browser, output)
  } catch (error) {
    for (const context of browser.contexts()) {
      for (const page of context.pages()) {
        const alerts = await page.locator('[role="alert"]:visible, .n-message:visible').allTextContents()
        console.error(recentApi.get(page), alerts)
      }
    }
    throw error
  }
}

async function runInventoryChecks(browser, output) {
  const owner = await browser.newPage({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN' })
  owner.setDefaultTimeout(12000)

  const today = toLocalIso(new Date())
  const expiringDate = addDaysIso(today, 15)
  const safeExpiryDate = addDaysIso(today, 180)
  const expectedWhp = addDaysIso(today, 7)
  const expectedEsi = addDaysIso(today, 14)

  await login(owner, 'owner')
  const me = await apiJson(owner, '/api/v1/me')
  const ranchId = me.active_ranch_id
  assert.ok(ranchId, 'active_ranch_id must exist')

  // Seed a zone with boundary polygon and an active flock inside it for map + livestock linkage
  const zone = await apiJson(owner, `/api/v1/ranches/${ranchId}/zones`, 'POST', {
    name: 'M7 North Paddock',
    area_ha: 42.5,
    land_use: 'PASTURE',
    boundary_geojson: {
      type: 'Polygon',
      coordinates: [[[151.58, -30.56], [151.586, -30.56], [151.586, -30.566], [151.58, -30.566], [151.58, -30.56]]],
    },
  })

  const flock = await apiJson(owner, `/api/v1/ranches/${ranchId}/flocks`, 'POST', {
    number: 'M7-FLK-01',
    name: 'M7 Merino Mob',
    flock_type: 'breeding',
    breed: 'Merino',
    zone_id: zone.id,
    quantity: 120,
    health_status: 'healthy',
    status: 'active',
    species: 'SHEEP',
    livestock_class: 'Ewes',
    dse_per_head: 1.5,
  })

  // Seed a second inventory (low stock) + feed + paddock input via API to verify 3 tabs & KPI filtering cleanly
  const lowStockVet = await apiJson(owner, `/api/v1/ranches/${ranchId}/inventories`, 'POST', {
    category: 'LIVESTOCK_TREATMENT',
    name: 'M7 Low Stock Vaccine',
    batch_no: 'VAC-LOW-02',
    expiry_date: safeExpiryDate,
    container_size: 250,
    unit: 'ml',
    remaining_qty: 2,
    low_stock_threshold: 5,
    cost_per_unit: 3.5,
    meat_whp_days: 0,
    esi_days: 0,
  })

  const feedItem = await apiJson(owner, `/api/v1/ranches/${ranchId}/inventories`, 'POST', {
    category: 'FEED',
    name: 'M7 Lucerne Hay',
    batch_no: 'HAY-2026',
    expiry_date: null,
    container_size: 500,
    unit: 'kg',
    remaining_qty: 2000,
    low_stock_threshold: 200,
    cost_per_unit: 0.45,
    meat_whp_days: 0,
    esi_days: 0,
  })

  const paddockInput = await apiJson(owner, `/api/v1/ranches/${ranchId}/inventories`, 'POST', {
    category: 'PADDOCK_INPUT',
    name: 'M7 Superphosphate',
    batch_no: 'FERT-09',
    expiry_date: safeExpiryDate,
    container_size: 1000,
    unit: 'kg',
    remaining_qty: 800,
    low_stock_threshold: 100,
    cost_per_unit: null,
    meat_whp_days: 0,
    esi_days: 0,
  })

  // =========================================================================
  // 1. OWNER: Inventory Page CRUD, 3 Tabs, KPI Filter Linkage, Cost Display
  // =========================================================================
  const initInvRes = responseFor(owner, 'GET', '/inventories')
  await nav(owner, 'inventory')
  await assertOk(owner, await initInvRes, 'owner inventory initial load')

  // Create a Vet & Drench item via Drawer (expiring in 15 days + Meat WHP 7d + ESI 14d + cost 1.25)
  await owner.getByTestId('inventory-create-btn').click()
  const createDrawer = owner.locator('.panel-dialog:visible').last()
  await fillInputByTestId(createDrawer, 'inventory-name-input', 'M7 Cydectin Drench')
  await fillInputByTestId(createDrawer, 'inventory-batch-input', 'DR-2026-A')
  await fillDateByTestId(createDrawer, 'inventory-expiry-input', expiringDate)
  await fillInputByTestId(createDrawer, 'inventory-remaining-qty-input', '10')
  await createDrawer.getByTestId('inventory-unit-select').click()
  await owner.getByTestId('inventory-unit-input').fill('mL')
  await owner.getByTestId('inventory-unit-input').press('Enter')
  await fillInputByTestId(createDrawer, 'inventory-container-size-input', '500')
  await fillInputByTestId(createDrawer, 'inventory-low-stock-input', '3')
  await fillInputByTestId(createDrawer, 'inventory-whp-days-input', '7')
  await fillInputByTestId(createDrawer, 'inventory-esi-days-input', '14')
  await fillInputByTestId(createDrawer, 'inventory-cost-input', '1.25')

  const createRes = responseFor(owner, 'POST', '/inventories')
  const reloadAfterCreate = responseFor(owner, 'GET', '/inventories')
  await createDrawer.getByTestId('inventory-drawer-submit-btn').click()
  const createdResp = await createRes
  await assertStatus(owner, createdResp, 201, 'create drench inventory')
  const drench = await createdResp.json()
  await assertOk(owner, await reloadAfterCreate, 'reload after create')
  await createDrawer.waitFor({ state: 'hidden' })

  const drenchRow = owner.getByTestId(`inventory-row-${drench.id}`)
  await drenchRow.waitFor()
  assert.equal((await owner.getByTestId(`inventory-expiry-${drench.id}`).innerText()).trim(), expiringDate)
  assert.match(await owner.getByTestId(`inventory-unit-cost-${drench.id}`).innerText(), /1\.25/)
  assert.match(await owner.getByTestId(`inventory-total-value-${drench.id}`).innerText(), /12\.50/)

  // Verify KPI strip filtering: EXPIRING shows drench & hides lowStockVet; LOW_STOCK shows lowStockVet & hides drench
  await owner.getByTestId('inventory-kpi-expiring').click()
  await drenchRow.waitFor()
  assert.equal(await owner.getByTestId(`inventory-row-${lowStockVet.id}`).count(), 0)

  await owner.getByTestId('inventory-kpi-low-stock').click()
  await owner.getByTestId(`inventory-row-${lowStockVet.id}`).waitFor()
  assert.equal(await drenchRow.count(), 0)

  await owner.getByTestId('inventory-kpi-all').click()
  await drenchRow.waitFor()
  await owner.getByTestId(`inventory-row-${lowStockVet.id}`).waitFor()
  await capture(owner, join(output, 'm7-inventory-owner.png'))

  // Switch tabs: FEED -> adequate KPI = 1; PADDOCK_INPUT -> null cost shows "—" (never 0.00)
  await owner.getByTestId('inventory-tab-FEED').click()
  await owner.getByTestId(`inventory-row-${feedItem.id}`).waitFor()
  await owner.getByTestId('inventory-kpi-adequate').click()
  await owner.getByTestId(`inventory-row-${feedItem.id}`).waitFor()

  await owner.getByTestId('inventory-tab-PADDOCK_INPUT').click()
  await owner.getByTestId(`inventory-row-${paddockInput.id}`).waitFor()
  assert.equal((await owner.getByTestId(`inventory-unit-cost-${paddockInput.id}`).innerText()).trim(), '—')
  assert.equal((await owner.getByTestId(`inventory-total-value-${paddockInput.id}`).innerText()).trim(), '—')

  // Delete unreferenced paddock input via RowActions + MConfirmModal
  await owner.getByTestId(`inventory-actions-${paddockInput.id}`).click()
  await owner.getByTestId(`inventory-actions-${paddockInput.id}-remove`).click()
  const deleteModal = owner.locator('.m-confirm-modal:visible').last()
  const delRes = responseFor(owner, 'DELETE', `/inventories/${paddockInput.id}`)
  const reloadAfterDel = responseFor(owner, 'GET', '/inventories')
  await deleteModal.getByTestId('inventory-delete-confirm-btn').click()
  await assertStatus(owner, await delRes, 204, 'delete unreferenced inventory')
  await assertOk(owner, await reloadAfterDel, 'reload after delete')
  await deleteModal.waitFor({ state: 'hidden' })
  await owner.getByTestId(`inventory-row-${paddockInput.id}`).waitFor({ state: 'detached' })
  assert.equal(await owner.getByTestId(`inventory-row-${paddockInput.id}`).count(), 0)

  // Switch back to Vet & Drench and verify en-AU DD/MM/YYYY date formatting
  await owner.getByTestId('inventory-tab-LIVESTOCK_TREATMENT').click()
  await drenchRow.waitFor()
  await owner.getByTestId('locale-toggle-btn').click()
  assert.equal((await owner.getByTestId(`inventory-expiry-${drench.id}`).innerText()).trim(), toAuDate(expiringDate))
  await owner.getByTestId('locale-toggle-btn').click()
  assert.equal((await owner.getByTestId(`inventory-expiry-${drench.id}`).innerText()).trim(), expiringDate)

  // =========================================================================
  // 2. OWNER: Apply Drawer (Live Preview, 409 INSUFFICIENT_STOCK, Success + History)
  // =========================================================================
  await owner.getByTestId(`inventory-apply-${drench.id}`).click()
  const applyDrawer = owner.locator('.panel-dialog:visible').last()
  await applyDrawer.getByTestId('inventory-apply-target-select').click()
  await owner.getByTestId(`inventory-apply-target-option-${flock.id}`).click()
  await fillDateByTestId(applyDrawer, 'inventory-apply-date-input', today)
  await fillInputByTestId(applyDrawer, 'inventory-apply-qty-input', '999')
  await fillInputByTestId(applyDrawer, 'inventory-apply-notes-input', 'Overdraw test')

  // Trigger 409 INSUFFICIENT_STOCK
  const overdrawRes = responseFor(owner, 'POST', `/inventories/${drench.id}/apply`)
  await applyDrawer.getByTestId('inventory-apply-submit-btn').click()
  const overdrawResp = await overdrawRes
  await assertStatus(owner, overdrawResp, 409, 'apply insufficient stock')
  const overdrawJson = await overdrawResp.json()
  assert.equal(overdrawJson.code, 'INSUFFICIENT_STOCK')
  await applyDrawer.locator('[role="alert"]:visible').waitFor()

  // Fix quantity to 2.5 -> verify live preview remaining=7.5 ml, WHP=today+7, ESI=today+14
  await fillInputByTestId(applyDrawer, 'inventory-apply-qty-input', '2.5')
  await fillInputByTestId(applyDrawer, 'inventory-apply-notes-input', 'Routine autumn drench')
  assert.match(await applyDrawer.getByTestId('inventory-apply-preview-remaining').innerText(), /7\.5/)
  assert.equal((await applyDrawer.getByTestId('inventory-apply-preview-whp').innerText()).trim(), expectedWhp)
  assert.equal((await applyDrawer.getByTestId('inventory-apply-preview-esi').innerText()).trim(), expectedEsi)
  assert.match(await applyDrawer.getByTestId('inventory-apply-preview-effective-whp').innerText(), new RegExp(expectedEsi))
  await capture(owner, join(output, 'm7-inventory-apply-drawer.png'))

  const applyReqPromise = owner.waitForRequest(
    req => req.method() === 'POST' && new URL(req.url()).pathname.endsWith(`/inventories/${drench.id}/apply`),
  )
  const applyRes = responseFor(owner, 'POST', `/inventories/${drench.id}/apply`)
  const reloadAfterApply = responseFor(owner, 'GET', '/inventories')
  await applyDrawer.getByTestId('inventory-apply-submit-btn').click()
  const applyReq = await applyReqPromise
  const sentBody = applyReq.postDataJSON()
  assert.ok(sentBody.client_uuid, 'client_uuid must be sent on apply')
  const applyResp = await applyRes
  await assertStatus(owner, applyResp, 201, 'apply drench 2.5 ml')
  const appRecord = await applyResp.json()
  await assertOk(owner, await reloadAfterApply, 'reload after apply')
  await applyDrawer.waitFor({ state: 'hidden' })

  assert.match(await drenchRow.innerText(), /7\.5/)

  // Open Applications History Drawer as Owner -> verify total_cost visible
  const histRes = responseFor(owner, 'GET', `/inventories/${drench.id}/applications`)
  await owner.getByTestId(`inventory-history-${drench.id}`).click()
  await assertOk(owner, await histRes, 'owner load application history')
  await owner.getByTestId(`inventory-application-row-${appRecord.id}`).waitFor()
  assert.match(await owner.getByTestId(`inventory-app-cost-${appRecord.id}`).innerText(), /3\.13/)
  await owner.getByTestId('inventory-history-done-btn').click()

  // =========================================================================
  // 同一物资补货、任务领用、财务来源筛选。
  await owner.getByTestId(`inventory-restock-${drench.id}`).click()
  await fillInputByTestId(owner, 'inventory-restock-qty-input', '5')
  await fillInputByTestId(owner, 'inventory-restock-total-input', '12.50')
  await fillInputByTestId(owner, 'inventory-restock-supplier-input', 'Test supplier')
  await capture(owner, join(output, 'inventory-restock.png'))
  const restockRes = responseFor(owner, 'POST', `/inventories/${drench.id}/restock`)
  await owner.getByTestId('inventory-restock-submit-btn').click()
  const received = await restockRes
  await assertStatus(owner, received, 201, 'restock')
  const restock = await received.json()
  assert.equal(restock.unit_cost, 2.5)
  await owner.getByTestId('inventory-restock-submit-btn').waitFor({ state: 'hidden' })
  await owner.getByTestId(`inventory-history-${drench.id}`).click()
  await owner.getByTestId(`inventory-restock-row-${restock.id}`).waitFor()
  await owner.getByTestId('inventory-history-done-btn').click()

  const task = await apiJson(owner, `/api/v1/ranches/${ranchId}/tasks`, 'POST', {
    title: 'Drench ewes', target_type: 'FLOCK', target_id: flock.id,
  })
  await nav(owner, 'tasks')
  await owner.getByTestId(`task-detail-${task.id}`).click()
  await owner.getByTestId('task-add-inventory-btn').click()
  await pickByTestId(owner, owner, 'task-inventory-select-0', drench.id)
  await fillInputByTestId(owner, 'task-inventory-qty-0', '1.5')
  await capture(owner, join(output, 'task-apply-stock.png'))
  const completeRes = responseFor(owner, 'POST', `/tasks/${task.id}/complete`)
  await owner.getByTestId('task-complete-btn').click()
  const completed = await completeRes
  await assertStatus(owner, completed, 200, 'complete with stock')
  assert.equal(completed.request().postDataJSON().inventory_applications[0].target_id, flock.id)
  await owner.getByTestId('task-detail-close-btn').click()
  const applications = await apiJson(owner, `/api/v1/ranches/${ranchId}/inventories/${drench.id}/applications`)
  const used = applications.find(row => row.task_id === task.id)
  assert.equal(used.total_cost, 3.75)
  await nav(owner, 'finance')
  await owner.getByTestId('finance-tab-transactions').click()
  await pickByTestId(owner, owner, 'finance-tx-source-filter', 'INVENTORY_RESTOCK')
  await owner.getByTestId(`finance-tx-row-${restock.synced_tx_id}`).waitFor()
  assert.equal(await owner.getByTestId(`finance-tx-row-${used.synced_tx_id}`).count(), 0)
  await pickByTestId(owner, owner, 'finance-tx-source-filter', 'INVENTORY_APPLICATION')
  await owner.getByTestId(`finance-tx-row-${used.synced_tx_id}`).waitFor()
  assert.equal(await owner.getByTestId(`finance-tx-row-${restock.synced_tx_id}`).count(), 0)

  // 3. CROSS-SITE LINKAGE: Livestock Page Red W Capsule & SALE Compliance Modal
  // =========================================================================
  await nav(owner, 'livestock')
  await owner.getByTestId('livestock-view-table-btn').click()
  const flockRow = owner.getByTestId(`flock-row-${flock.id}`)
  await flockRow.waitFor()
  const whpBadge = owner.getByTestId(`flock-whp-badge-${flock.id}`)
  await whpBadge.waitFor()
  assert.match(await whpBadge.innerText(), new RegExp(expectedEsi))

  // Toggle en-AU -> verify W badge formats cutoff date as DD/MM/YYYY
  await owner.getByTestId('locale-toggle-btn').click()
  assert.match(await whpBadge.innerText(), new RegExp(toAuDate(expectedEsi).replace(/\//g, '\\/')))
  await owner.getByTestId('locale-toggle-btn').click()

  // Open Movement Audit -> New Movement -> select SALE -> verify MConfirmModal intercepts before POST
  await owner.getByTestId(`flock-movement-audit-${flock.id}`).click()
  const auditDrawer = owner.locator('.panel-dialog:visible').last()
  await auditDrawer.getByTestId('flock-new-movement-btn').click()
  const moveDrawer = owner.locator('.panel-dialog:visible').last()
  await pickByTestId(owner, moveDrawer, 'movement-type-select', 'SALE')
  await moveDrawer.getByTestId('movement-whp-banner').waitFor()
  await fillInputByTestId(moveDrawer, 'movement-delta-input', '5')

  let prematureSalePosted = false
  const onSaleReq = req => {
    if (req.method() === 'POST' && new URL(req.url()).pathname.endsWith(`/flocks/${flock.id}/movements`)) {
      prematureSalePosted = true
    }
  }
  owner.on('request', onSaleReq)
  await moveDrawer.getByTestId('movement-submit-btn').click()
  await owner.getByTestId('livestock-sale-whp-modal').waitFor()
  assert.equal(prematureSalePosted, false, 'SALE must NOT post before MConfirmModal confirmation')
  assert.match(await owner.getByTestId('livestock-sale-whp-modal').innerText(), new RegExp(expectedEsi))
  await capture(owner, join(output, 'm7-livestock-whp-sale-modal.png'))

  // Cancel modal first -> still no POST
  await owner.getByTestId('livestock-sale-whp-cancel-btn').click()
  await owner.getByTestId('livestock-sale-whp-modal').waitFor({ state: 'hidden' })
  assert.equal(prematureSalePosted, false, 'Cancelling SALE warning must not submit')
  owner.off('request', onSaleReq)

  // Submit again & Confirm -> POST /movements succeeds with 201
  await moveDrawer.getByTestId('movement-submit-btn').click()
  await owner.getByTestId('livestock-sale-whp-modal').waitFor()
  await fillInputByTestId(owner, 'livestock-sale-whp-reason-input', '   ')
  assert.equal(await owner.getByTestId('livestock-sale-whp-confirm-btn').isDisabled(), true)
  await fillInputByTestId(owner, 'livestock-sale-whp-reason-input', 'NVD checked')
  const livestockSaleRes = responseFor(owner, 'POST', `/flocks/${flock.id}/movements`)
  await owner.getByTestId('livestock-sale-whp-confirm-btn').click()
  const saleResponse = await livestockSaleRes
  await assertStatus(owner, saleResponse, 201, 'livestock confirmed SALE')
  assert.equal(saleResponse.request().postDataJSON().confirm_withholding_override, true)
  assert.equal((await saleResponse.json()).notes, 'NVD checked')
  await moveDrawer.waitFor({ state: 'hidden' })

  // 当前仍处于休药期，但预排截止日次日出售无需强制放行。
  await owner.getByTestId(`flock-movement-audit-${flock.id}`).click()
  await owner.getByTestId('flock-new-movement-btn').click()
  await pickByTestId(owner, moveDrawer, 'movement-type-select', 'SALE')
  await fillDateByTestId(owner, 'movement-date-input', addDaysIso(expectedEsi, 1))
  const scheduled = responseFor(owner, 'POST', `/flocks/${flock.id}/movements`)
  await owner.getByTestId('movement-submit-btn').click()
  const scheduledResponse = await scheduled
  await assertStatus(owner, scheduledResponse, 201, 'scheduled SALE after cutoff')
  assert.equal(scheduledResponse.request().postDataJSON().confirm_withholding_override, undefined)
  await moveDrawer.waitFor({ state: 'hidden' })

  // 当前列表不显示已到期的休药期。补录截止日当天的出售时，依靠 409 重新进入确认流程。
  const historical = await apiJson(owner, `/api/v1/ranches/${ranchId}/flocks`, 'POST', {
    number: 'M7-HIST', name: 'Historical Mob', flock_type: 'mixed', breed: 'Merino',
    zone_id: null, quantity: 10, health_status: 'healthy', status: 'active',
  })
  const historicalUntil = addDaysIso(today, -7)
  await apiJson(owner, `/api/v1/ranches/${ranchId}/inventories/${drench.id}/apply`, 'POST', {
    target_type: 'FLOCK', target_id: historical.id, applied_date: addDaysIso(today, -21), quantity_used: 1,
  })
  await owner.reload()
  await owner.getByTestId('livestock-view-table-btn').click()
  await owner.getByTestId(`flock-movement-audit-${historical.id}`).click()
  await owner.getByTestId('flock-new-movement-btn').click()
  await pickByTestId(owner, moveDrawer, 'movement-type-select', 'SALE')
  await fillDateByTestId(owner, 'movement-date-input', historicalUntil)
  const historicalPath = `/flocks/${historical.id}/movements`
  const blocked = responseFor(owner, 'POST', historicalPath)
  await owner.getByTestId('movement-submit-btn').click()
  const conflict = await blocked
  await assertStatus(owner, conflict, 409, 'historical SALE on cutoff')
  assert.equal((await conflict.json()).code, 'FLOCK_IN_WITHHOLDING')
  await owner.getByTestId('livestock-sale-whp-modal').waitFor()
  assert.match(await owner.getByTestId('livestock-sale-whp-modal').innerText(), new RegExp(historicalUntil))
  await fillInputByTestId(owner, 'livestock-sale-whp-reason-input', 'NVD verified for historical sale')
  const retried = responseFor(owner, 'POST', historicalPath)
  await owner.getByTestId('livestock-sale-whp-confirm-btn').click()
  const accepted = await retried
  await assertStatus(owner, accepted, 201, 'historical SALE override')
  assert.equal(accepted.request().postDataJSON().client_uuid, conflict.request().postDataJSON().client_uuid)
  await moveDrawer.waitFor({ state: 'hidden' })

  // =========================================================================
  // 4. CROSS-SITE LINKAGE: Zones Map Red W Bubble, Hover Tooltip, ZoneDetailDrawer & SALE Intercept
  // =========================================================================
  const mapSummaryRes = responseFor(owner, 'GET', '/zones/map-summary')
  await nav(owner, 'zones')
  await assertOk(owner, await mapSummaryRes, 'map summary load')

  const bubble = owner.getByTestId(`map-flock-bubble-${zone.id}`)
  await bubble.waitFor()
  await owner.getByTestId(`map-flock-whp-badge-${zone.id}`).waitFor()

  // Hover flock bubble -> verify tooltip shows flock name and formatted withholding_until
  await bubble.hover()
  const tooltip = owner.getByTestId(`map-flock-whp-tooltip-${zone.id}`)
  await tooltip.waitFor()
  assert.match(await tooltip.innerText(), /M7 Merino Mob/)
  assert.match(await tooltip.innerText(), new RegExp(expectedEsi))
  await capture(owner, join(output, 'm7-zones-map-bubble-whp.png'))

  // Click zone label to open ZoneDetailDrawer -> verify red W capsule & cutoff date
  await owner.getByTestId(`map-zone-label-${zone.id}`).click()
  await owner.getByTestId('zone-detail-drawer').waitFor()
  const drawerWhp = owner.getByTestId(`zone-detail-flock-whp-${flock.id}`)
  await drawerWhp.waitFor()
  assert.match(await drawerWhp.innerText(), new RegExp(expectedEsi))
  await capture(owner, join(output, 'm7-zones-map-whp.png'))

  // ZoneDetailDrawer Quick Movement -> SALE -> verify MConfirmModal intercepts & confirms
  await owner.getByTestId('zone-quick-movement-btn').click()
  const quickMoveDrawer = owner.getByTestId('zone-quick-movement-drawer')
  await quickMoveDrawer.waitFor()
  await pickByTestId(owner, quickMoveDrawer, 'quick-movement-type-select', 'SALE')
  await quickMoveDrawer.getByTestId('quick-movement-whp-banner').waitFor()
  await fillInputByTestId(quickMoveDrawer, 'quick-movement-delta-input', '3')

  let prematureZoneSale = false
  const onZoneSaleReq = req => {
    if (req.method() === 'POST' && new URL(req.url()).pathname.endsWith(`/flocks/${flock.id}/movements`)) {
      prematureZoneSale = true
    }
  }
  owner.on('request', onZoneSaleReq)
  await owner.getByTestId('quick-movement-submit-btn').click()
  await owner.getByTestId('zone-sale-whp-modal').waitFor()
  assert.equal(prematureZoneSale, false, 'Zone quick SALE must NOT post before confirmation')
  assert.match(await owner.getByTestId('zone-sale-whp-modal').innerText(), new RegExp(expectedEsi))
  owner.off('request', onZoneSaleReq)

  await fillInputByTestId(owner, 'zone-sale-whp-reason-input', 'NVD checked')
  const zoneSaleRes = responseFor(owner, 'POST', `/flocks/${flock.id}/movements`)
  await owner.getByTestId('zone-sale-whp-confirm-btn').click()
  await assertStatus(owner, await zoneSaleRes, 201, 'zone detail confirmed SALE')
  await owner.getByTestId('zone-sale-whp-modal').waitFor({ state: 'hidden' })
  await owner.close()

  // =========================================================================
  // 5. OPERATOR ROLE (asset:operate, finance:none):
  //    Cost columns & total_cost HIDDEN (never 0.00), can apply, cannot create
  // =========================================================================
  const op = await browser.newPage({ viewport: { width: 1280, height: 900 }, locale: 'zh-CN' })
  op.setDefaultTimeout(12000)
  await login(op, 'operator')
  const opInvRes = responseFor(op, 'GET', '/inventories')
  await nav(op, 'inventory')
  const opInvResp = await opInvRes
  await assertOk(op, opInvResp, 'operator inventory load')
  const opInvJson = await opInvResp.json()
  const opDrench = opInvJson.find(item => item.id === drench.id)
  assert.ok(opDrench, 'operator must see drench inventory')
  assert.equal(Object.hasOwn(opDrench, 'cost_per_unit'), false, 'API must redact cost_per_unit for operator')
  assert.equal(Object.hasOwn(opDrench, 'total_value'), false, 'API must redact total_value for operator')

  await op.getByTestId(`inventory-row-${drench.id}`).waitFor()
  assert.equal(await op.getByTestId('inventory-create-btn').count(), 0, 'operator must not see create button')
  assert.equal(await op.getByTestId(`inventory-unit-cost-${drench.id}`).count(), 0, 'operator must not see unit cost cell')
  assert.equal(await op.getByTestId(`inventory-total-value-${drench.id}`).count(), 0, 'operator must not see total value cell')
  assert.equal((await op.getByTestId(`inventory-row-${drench.id}`).innerText()).includes('0.00'), false, 'never render 0.00 when redacted')
  await capture(op, join(output, 'm7-inventory-operator-redacted.png'))

  // Operator opens application history -> total_cost completely hidden
  const opHistRes = responseFor(op, 'GET', `/inventories/${drench.id}/applications`)
  await op.getByTestId(`inventory-history-${drench.id}`).click()
  const opHistResp = await opHistRes
  await assertOk(op, opHistResp, 'operator load history')
  const opApps = await opHistResp.json()
  assert.equal(Object.hasOwn(opApps[0], 'total_cost'), false, 'API must redact total_cost for operator')
  await op.getByTestId(`inventory-application-row-${appRecord.id}`).waitFor()
  const redacted = op.getByTestId(`inventory-restock-row-${restock.id}`)
  await redacted.waitFor()
  assert.doesNotMatch(await redacted.innerText(), /12\.50|2\.50/)
  assert.equal(await op.getByTestId(`inventory-restock-${drench.id}`).count(), 0)
  assert.equal(await op.getByTestId(`inventory-app-cost-${appRecord.id}`).count(), 0, 'operator must not see total_cost cell')
  assert.equal((await op.getByTestId('inventory-history-drawer').innerText()).includes('0.00'), false)
  await op.getByTestId('inventory-history-done-btn').click()

  // Operator can record an application (1 ml)
  await op.getByTestId(`inventory-apply-${drench.id}`).click()
  const opApplyDrawer = op.locator('.panel-dialog:visible').last()
  await fillInputByTestId(opApplyDrawer, 'inventory-apply-qty-input', '1')
  const opApplyRes = responseFor(op, 'POST', `/inventories/${drench.id}/apply`)
  await opApplyDrawer.getByTestId('inventory-apply-submit-btn').click()
  await assertStatus(op, await opApplyRes, 201, 'operator apply 1 ml')
  await op.close()

  // =========================================================================
  // 6. MANAGER (admin without finance:sensitive) & VIEWER (read-only):
  //    Verify cost redaction on manager + read-only UI on viewer
  // =========================================================================
  const manager = await browser.newPage({ viewport: { width: 1280, height: 900 }, locale: 'zh-CN' })
  manager.setDefaultTimeout(12000)
  await login(manager, 'manager')
  const mgrInvRes = responseFor(manager, 'GET', '/inventories')
  await nav(manager, 'inventory')
  await assertOk(manager, await mgrInvRes, 'manager inventory load')
  await manager.getByTestId(`inventory-row-${drench.id}`).waitFor()
  assert.equal(await manager.getByTestId(`inventory-unit-cost-${drench.id}`).count(), 0, 'non-sensitive admin must not see unit cost')
  assert.equal(await manager.getByTestId(`inventory-total-value-${drench.id}`).count(), 0, 'non-sensitive admin must not see total value')
  await manager.getByTestId(`inventory-restock-${drench.id}`).click()
  await manager.getByTestId('inventory-restock-qty-input').waitFor()
  assert.equal(await manager.getByTestId('inventory-restock-total-input').count(), 0)
  assert.equal(await manager.getByTestId('inventory-restock-unit-cost-input').count(), 0)
  await manager.close()

  const viewer = await browser.newPage({ viewport: { width: 1280, height: 900 }, locale: 'zh-CN' })
  viewer.setDefaultTimeout(12000)
  await login(viewer, 'viewer')
  const viewerInvRes = responseFor(viewer, 'GET', '/inventories')
  await nav(viewer, 'inventory')
  await assertOk(viewer, await viewerInvRes, 'viewer inventory load')
  await viewer.getByTestId(`inventory-row-${drench.id}`).waitFor()
  assert.equal(await viewer.getByTestId('inventory-create-btn').count(), 0, 'viewer must not see create button')
  assert.equal(await viewer.getByTestId(`inventory-apply-${drench.id}`).count(), 0, 'viewer must not see apply button')
  assert.equal(await viewer.getByTestId(`inventory-unit-cost-${drench.id}`).count(), 0, 'viewer must not see unit cost')
  await viewer.close()

  console.log('通过 M7-B 补货、任务领用、财务来源筛选、库存 CRUD、KPI 筛选、施用登记与 409 校验、权限脱敏及休药期联动验收')
}
