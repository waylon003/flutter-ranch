import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { capture, fillDateByTestId, fillInputByTestId, selectOptionByTestId } from './controls.mjs'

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

function auFyRange(iso) {
  const [y, m] = iso.split('-').map(Number)
  const startYear = m >= 7 ? y : y - 1
  return { from: `${startYear}-07-01`, to: `${startYear + 1}-06-30` }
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

async function assertOk(page, res, label) {
  if (!res.ok()) {
    const alerts = await page.locator('[role="alert"]:visible').allTextContents().catch(() => [])
    const body = await res.text().catch(() => '')
    throw new Error(`${label} failed: HTTP ${res.status()} url=${res.url()} alerts=${JSON.stringify(alerts)} body=${body.slice(0, 300)}`)
  }
}

async function login(page, account) {
  await page.goto(origin() + '/login')
  await page.getByTestId('login-account-field').locator('input').fill(account + '@example.test')
  await page.getByTestId('login-password-field').locator('input').fill('workspace-fixture-2026')
  const response = page.waitForResponse(res => new URL(res.url()).pathname.endsWith('/auth/sessions'))
  await page.getByTestId('login-submit-btn').click()
  const result = await response
  if (result.status() === 400 && (await result.json()).code === 'LEGAL_VERSION_REQUIRED') {
    await page.locator('#accept').check()
    const retry = page.waitForResponse(res => new URL(res.url()).pathname.endsWith('/auth/sessions'))
    await page.getByTestId('login-submit-btn').click()
    const retried = await retry
    await assertOk(page, retried, `login(${account})`)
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

export async function checkM6CalendarReports({ browser, output }) {
  const owner = await browser.newPage({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN' })
  owner.setDefaultTimeout(12000)

  const today = toLocalIso(new Date())
  const d1 = addDaysIso(today, -3)
  const d2 = addDaysIso(today, -2)
  const d3 = addDaysIso(today, -1)
  const d4 = today
  const fy = auFyRange(today)

  await login(owner, 'owner')

  const me = await apiJson(owner, '/api/v1/me')
  const ranchId = me.active_ranch_id
  assert.ok(ranchId, 'active_ranch_id must be present')

  const members = await apiJson(owner, `/api/v1/ranches/${ranchId}/members`)
  const operatorMember = members.find(m => m.role === 'operator' && m.status === 'active' && m.user_id)
  assert.ok(operatorMember?.user_id, 'operator member must exist in fixture')

  const enterprise = await apiJson(owner, `/api/v1/ranches/${ranchId}/enterprises`, 'POST', {
    name: 'M6 Merino Enterprise',
    category: 'SHEEP',
    unit_basis: 'DSE',
  })

  const flock = await apiJson(owner, `/api/v1/ranches/${ranchId}/flocks`, 'POST', {
    number: 'M6-001',
    name: 'M6 Recon Flock',
    flock_type: 'breeding',
    breed: 'Merino',
    zone_id: null,
    quantity: 500,
    health_status: 'healthy',
    status: 'active',
    species: 'SHEEP',
    livestock_class: 'Ewes',
    enterprise_id: enterprise.id,
    dse_per_head: 2,
  })

  // Opening = 500; Births +60 (d1), Purchases +40 (d2), Sales -100 (d3), Deaths -10 (d3), Count Adjust -5 (d4)
  // Current (d4) = 485; Historical as_of=d2 = 600
  const seedMovements = [
    { event_type: 'BIRTH', headcount_delta: 60, event_date: d1, notes: 'M6 lambing' },
    { event_type: 'PURCHASE', headcount_delta: 40, event_date: d2, notes: 'M6 ewe purchase' },
    { event_type: 'SALE', headcount_delta: -100, event_date: d3, notes: 'M6 saleyard' },
    { event_type: 'DEATH', headcount_delta: -10, event_date: d3, notes: 'M6 loss' },
    { event_type: 'COUNT_ADJUST', headcount_delta: -5, event_date: d4, notes: 'M6 muster adjust' },
  ]
  const createdMovements = []
  for (const mv of seedMovements) {
    createdMovements.push(
      await apiJson(owner, `/api/v1/ranches/${ranchId}/flocks/${flock.id}/movements`, 'POST', {
        ...mv,
        client_uuid: crypto.randomUUID(),
        source_ref_type: 'MANUAL',
      }),
    )
  }

  const operatorTask = await apiJson(owner, `/api/v1/ranches/${ranchId}/tasks`, 'POST', {
    client_uuid: crypto.randomUUID(),
    title: 'M6 Operator Fence Check',
    task_category: 'PADDOCK',
    target_type: 'NONE',
    assignee_user_id: operatorMember.user_id,
    planned_date: d3,
    notes: 'Check south fence',
  })

  const ownerTask = await apiJson(owner, `/api/v1/ranches/${ranchId}/tasks`, 'POST', {
    client_uuid: crypto.randomUUID(),
    title: 'M6 Owner Drafting Task',
    task_category: 'LIVESTOCK',
    target_type: 'NONE',
    assignee_user_id: me.id,
    planned_date: d2,
    notes: 'Draft ewes before shearing',
  })

  const noteA = await apiJson(owner, `/api/v1/ranches/${ranchId}/notes`, 'POST', {
    note_date: d3,
    note_type: 'NOTE',
    title: 'M6 Shearing Prep',
    content: 'Book shearers for next month',
    related_user_id: me.id,
  })

  const noteB = await apiJson(owner, `/api/v1/ranches/${ranchId}/notes`, 'POST', {
    note_date: d3,
    note_type: 'LEAVE',
    title: 'M6 Owner Leave',
    content: 'Off-farm meeting',
    related_user_id: me.id,
  })

  // =========================================================================
  // 1. OWNER CALENDAR: All 5 types, Month/Week toggle, Fold/Expand, Type & Member
  //    filters, Rainfall validation + Create/Edit/Delete, Direct jumps
  // =========================================================================
  const ownerInitCalRes = responseFor(owner, 'GET', '/calendar')
  await nav(owner, 'calendar')
  await assertOk(owner, await ownerInitCalRes, 'owner calendar initial load')
  await owner.getByTestId('calendar-month-grid').waitFor()
  await owner.getByTestId(`calendar-event-TASK-${ownerTask.id}`).waitFor()

  // Fold/expand on d3 (5 events: 2 movements + 1 operator task + 2 notes > 3 visible cap)
  const expandBtn = owner.getByTestId(`calendar-day-expand-${d3}`)
  await expandBtn.waitFor()
  await expandBtn.click()
  await owner.getByTestId(`calendar-day-collapse-${d3}`).waitFor()
  await owner.getByTestId(`calendar-event-TASK-${operatorTask.id}`).waitFor()
  await owner.getByTestId(`calendar-event-NOTE-${noteA.id}`).waitFor()
  await owner.getByTestId(`calendar-event-LEAVE-${noteB.id}`).waitFor()
  await capture(owner, join(output, 'm6-calendar-month.png'))
  await owner.getByTestId(`calendar-day-collapse-${d3}`).click()
  await expandBtn.waitFor()

  // Week View switch & period navigation
  const weekRes = responseFor(owner, 'GET', '/calendar')
  await owner.getByTestId('calendar-view-week-btn').click()
  await assertOk(owner, await weekRes, 'owner calendar week view')
  await owner.getByTestId('calendar-week-grid').waitFor()
  assert.equal((await owner.getByTestId(`calendar-week-date-${d4}`).innerText()).trim(), d4)
  await capture(owner, join(output, 'm6-calendar-week.png'))

  const prevRes = responseFor(owner, 'GET', '/calendar')
  await owner.getByTestId('calendar-prev-btn').click()
  await assertOk(owner, await prevRes, 'owner calendar prev week')
  const todayRes = responseFor(owner, 'GET', '/calendar')
  await owner.getByTestId('calendar-today-btn').click()
  await assertOk(owner, await todayRes, 'owner calendar today')
  await owner.getByTestId(`calendar-week-date-${d4}`).waitFor()

  // Colored type filter: toggle off MOVEMENT -> types query excludes MOVEMENT
  const filterOffMoveRes = responseFor(owner, 'GET', '/calendar')
  await owner.getByTestId('calendar-filter-MOVEMENT').click()
  const resOffMove = await filterOffMoveRes
  await assertOk(owner, resOffMove, 'owner calendar filter off movement')
  assert.equal((new URL(resOffMove.url()).searchParams.get('types') || '').includes('MOVEMENT'), false)
  assert.equal(await owner.locator('[data-event-type="MOVEMENT"]').count(), 0)

  const clearFilterRes = responseFor(owner, 'GET', '/calendar')
  await owner.getByTestId('calendar-clear-filters-btn').click()
  await assertOk(owner, await clearFilterRes, 'owner calendar clear filters')

  // Member filter (user_id param): owner filters by operator -> shows operatorTask, hides ownerTask & ownerLeave
  const memberFilterRes = responseFor(owner, 'GET', '/calendar')
  await selectOptionByTestId(
    owner,
    owner,
    'calendar-member-filter',
    operatorMember.display_name || operatorMember.identifier_hint,
  )
  const resMember = await memberFilterRes
  await assertOk(owner, resMember, 'owner calendar member filter')
  assert.equal(new URL(resMember.url()).searchParams.get('user_id'), operatorMember.user_id)
  await owner.getByTestId(`calendar-event-TASK-${operatorTask.id}`).waitFor()
  assert.equal(await owner.getByTestId(`calendar-event-TASK-${ownerTask.id}`).count(), 0)
  assert.equal(await owner.getByTestId(`calendar-event-LEAVE-${noteB.id}`).count(), 0)

  const clearMemberRes = responseFor(owner, 'GET', '/calendar')
  await owner.getByTestId('calendar-clear-filters-btn').click()
  await assertOk(owner, await clearMemberRes, 'owner calendar clear member filter')

  // Rainfall CRUD: negative validation guard -> create 14.5 mm -> edit 18.5 mm -> delete via MConfirmModal
  await owner.getByTestId('calendar-add-note-btn').click()
  const drawer = owner.locator('.panel-dialog:visible').last()
  await drawer.getByTestId('calendar-note-type-RAINFALL').click()
  await fillDateByTestId(drawer, 'calendar-note-date-input', d4)
  await fillInputByTestId(drawer, 'calendar-note-title-input', 'M6 Gauge Reading')
  await fillInputByTestId(drawer, 'calendar-note-rainfall-input', '-2.5')
  await drawer.getByTestId('calendar-note-rainfall-error').waitFor()
  assert.equal(await drawer.getByTestId('calendar-note-submit-btn').isDisabled(), true)

  await fillInputByTestId(drawer, 'calendar-note-rainfall-input', '14.5')
  await fillInputByTestId(drawer, 'calendar-note-content-input', 'Steady afternoon rain')
  const createNoteRes = responseFor(owner, 'POST', '/notes')
  const reloadAfterCreate = responseFor(owner, 'GET', '/calendar')
  await drawer.getByTestId('calendar-note-submit-btn').click()
  const createdNoteResp = await createNoteRes
  await assertOk(owner, createdNoteResp, 'create rainfall note')
  assert.equal(createdNoteResp.status(), 201)
  const createdRain = await createdNoteResp.json()
  await assertOk(owner, await reloadAfterCreate, 'reload calendar after rainfall create')
  await drawer.waitFor({ state: 'hidden' })

  const rainChip = owner.getByTestId(`calendar-event-RAINFALL-${createdRain.id}`)
  await rainChip.waitFor()
  await rainChip.click()
  const detailDrawer = owner.locator('.panel-dialog:visible').last()
  assert.match(await detailDrawer.getByTestId('calendar-detail-rainfall').innerText(), /14\.5/)

  await detailDrawer.getByTestId('calendar-note-edit-btn').click()
  const editDrawer = owner.locator('.panel-dialog:visible').last()
  await fillInputByTestId(editDrawer, 'calendar-note-rainfall-input', '18.5')
  const patchNoteRes = responseFor(owner, 'PATCH', `/notes/${createdRain.id}`)
  const reloadAfterPatch = responseFor(owner, 'GET', '/calendar')
  await editDrawer.getByTestId('calendar-note-submit-btn').click()
  await assertOk(owner, await patchNoteRes, 'patch rainfall note')
  await assertOk(owner, await reloadAfterPatch, 'reload calendar after patch')
  await editDrawer.waitFor({ state: 'hidden' })

  await rainChip.click()
  const detailDrawer2 = owner.locator('.panel-dialog:visible').last()
  assert.match(await detailDrawer2.getByTestId('calendar-detail-rainfall').innerText(), /18\.5/)
  await detailDrawer2.getByTestId('calendar-note-delete-btn').click()
  const confirmModal = owner.locator('.m-confirm-modal:visible').last()
  const deleteNoteRes = responseFor(owner, 'DELETE', `/notes/${createdRain.id}`)
  const reloadAfterDelete = responseFor(owner, 'GET', '/calendar')
  await confirmModal.getByTestId('calendar-note-delete-confirm-btn').click()
  const deletedResp = await deleteNoteRes
  await assertOk(owner, deletedResp, 'delete rainfall note')
  assert.equal(deletedResp.status(), 204)
  await assertOk(owner, await reloadAfterDelete, 'reload calendar after delete')
  assert.equal(await rainChip.count(), 0)

  // Jump from Movement event drawer directly to Livestock page
  await owner.getByTestId(`calendar-event-MOVEMENT-${createdMovements[0].id}`).click()
  const moveDrawer = owner.locator('.panel-dialog:visible').last()
  await moveDrawer.getByTestId('calendar-goto-livestock-btn').click()
  await owner.waitForURL('**/ranch/livestock**')

  // =========================================================================
  // 2. OWNER LIVESTOCK: Historical Snapshot (as_of) Read-Only Banner & Disabling,
  //    Reconciliation Report Summary & CSV Export, en-AU DD/MM/YYYY
  // =========================================================================
  await owner.getByTestId('livestock-view-table-btn').click()
  const flockRow = owner.getByTestId(`flock-row-${flock.id}`)
  await flockRow.waitFor()
  assert.match(await flockRow.innerText(), /\b485\b/, 'live headcount must be 485')

  const snapshotRes = responseFor(owner, 'GET', '/flocks')
  await fillDateByTestId(owner, 'livestock-as-of-picker', d2)
  const snapResp = await snapshotRes
  await assertOk(owner, snapResp, 'historical flocks snapshot')
  assert.equal(new URL(snapResp.url()).searchParams.get('as_of'), d2)

  await owner.getByTestId('livestock-snapshot-banner').waitFor()
  const bannerTextZh = await owner.getByTestId('livestock-snapshot-banner-title').innerText()
  assert.match(bannerTextZh, new RegExp(d2))
  assert.equal(await owner.getByTestId('livestock-add-flock-btn').isDisabled(), true, 'add flock must be disabled in snapshot mode')
  assert.match(await flockRow.innerText(), /\b600\b/, 'historical snapshot headcount as of d2 must be 600')
  await capture(owner, join(output, 'm6-livestock-snapshot.png'))

  // Switch to Reconciliation Report Tab
  const reconRes = responseFor(owner, 'GET', '/reports/livestock-reconciliation')
  await owner.getByTestId('livestock-tab-reconciliation').click()
  await assertOk(owner, await reconRes, 'reconciliation initial load')
  await owner.getByTestId('livestock-reconciliation-panel').waitFor()

  const reconEntRes = responseFor(owner, 'GET', '/reports/livestock-reconciliation')
  await selectOptionByTestId(owner, owner, 'reconciliation-enterprise-filter', 'M6 Merino Enterprise')
  await assertOk(owner, await reconEntRes, 'reconciliation enterprise filter')

  await owner.getByTestId(`reconciliation-row-${flock.id}`).waitFor()
  assert.equal((await owner.getByTestId('reconciliation-summary-opening').innerText()).replace(/,/g, '').trim(), '500')
  assert.equal((await owner.getByTestId('reconciliation-summary-births').innerText()).replace(/,/g, '').trim(), '60')
  assert.equal((await owner.getByTestId('reconciliation-summary-purchases').innerText()).replace(/,/g, '').trim(), '40')
  assert.equal((await owner.getByTestId('reconciliation-summary-sales').innerText()).replace(/,/g, '').trim(), '100')
  assert.equal((await owner.getByTestId('reconciliation-summary-deaths').innerText()).replace(/,/g, '').trim(), '10')
  assert.equal((await owner.getByTestId('reconciliation-summary-adjustments').innerText()).replace(/,/g, '').trim(), '-5')
  assert.equal((await owner.getByTestId('reconciliation-summary-closing').innerText()).replace(/,/g, '').trim(), '485')
  assert.equal((await owner.getByTestId('reconciliation-summary-check').innerText()).replace(/,/g, '').trim(), '0')
  await capture(owner, join(output, 'm6-livestock-reconciliation.png'))

  // Export CSV (format=csv)
  const csvResPromise = owner.waitForResponse(
    res =>
      res.request().method() === 'GET' &&
      new URL(res.url()).pathname.endsWith('/reports/livestock-reconciliation') &&
      new URL(res.url()).searchParams.get('format') === 'csv',
  )
  const [download, csvResp] = await Promise.all([
    owner.waitForEvent('download'),
    csvResPromise,
    owner.getByTestId('reconciliation-export-csv-btn').click(),
  ])
  await assertOk(owner, csvResp, 'reconciliation csv export')
  assert.match(csvResp.headers()['content-type'] || '', /text\/csv/i)
  assert.equal(await download.failure(), null)
  const csvPath = await download.path()
  const csvRaw = await readFile(csvPath)
  assert.equal(csvRaw[0], 0xef, 'CSV must begin with UTF-8 BOM')
  assert.equal(csvRaw[1], 0xbb)
  assert.equal(csvRaw[2], 0xbf)
  const csvText = csvRaw.toString('utf8').replace(/^\uFEFF/, '')
  assert.match(csvText, /flock_id,flock_name,opening_head/)
  assert.match(csvText, /,Total,500,60,40,0,100,10,0,-5,485,0/)

  // Switch to en-AU -> verify DD/MM/YYYY across Reconciliation, Snapshot & Calendar
  await owner.getByTestId('locale-toggle-btn').click()
  const expectedFyAu = `${toAuDate(fy.from)} – ${toAuDate(fy.to)}`
  assert.equal((await owner.getByTestId('reconciliation-range-display').innerText()).trim(), expectedFyAu)
  assert.equal(await owner.getByTestId('reconciliation-from-picker').locator('input').inputValue(), toAuDate(fy.from))
  assert.equal(await owner.getByTestId('reconciliation-to-picker').locator('input').inputValue(), toAuDate(fy.to))
  await capture(owner, join(output, 'm6-livestock-reconciliation-en-au.png'))

  await owner.getByTestId('livestock-tab-flocks').click()
  await owner.getByTestId('livestock-snapshot-banner').waitFor()
  const bannerTextAu = await owner.getByTestId('livestock-snapshot-banner-title').innerText()
  assert.match(bannerTextAu, new RegExp(toAuDate(d2).replace(/\//g, '\\/')))
  assert.equal(await owner.getByTestId('livestock-as-of-picker').locator('input').inputValue(), toAuDate(d2))

  // Click Back to Today -> banner disappears and live headcount 485 returns
  const backTodayRes = responseFor(owner, 'GET', '/flocks')
  await owner.getByTestId('livestock-as-of-today-btn').click()
  await assertOk(owner, await backTodayRes, 'livestock back to today')
  assert.equal(await owner.getByTestId('livestock-snapshot-banner').count(), 0)
  assert.equal(await owner.getByTestId('livestock-add-flock-btn').isDisabled(), false)
  assert.match(await flockRow.innerText(), /\b485\b/)

  // Calendar in en-AU: Week View header dates & Event Detail Drawer date = DD/MM/YYYY + Jump to Tasks
  const calAuRes = responseFor(owner, 'GET', '/calendar')
  await nav(owner, 'calendar')
  await assertOk(owner, await calAuRes, 'owner calendar en-AU load')
  const calWeekAuRes = responseFor(owner, 'GET', '/calendar')
  await owner.getByTestId('calendar-view-week-btn').click()
  await assertOk(owner, await calWeekAuRes, 'owner calendar en-AU week view')
  assert.equal((await owner.getByTestId(`calendar-week-date-${d4}`).innerText()).trim(), toAuDate(d4))
  await owner.getByTestId(`calendar-event-TASK-${operatorTask.id}`).click()
  const auDetailDrawer = owner.locator('.panel-dialog:visible').last()
  assert.equal((await auDetailDrawer.getByTestId('calendar-detail-date').innerText()).trim(), toAuDate(d3))
  await capture(owner, join(output, 'm6-calendar-en-au.png'))
  await auDetailDrawer.getByTestId('calendar-goto-task-btn').click()
  await owner.waitForURL('**/ranch/tasks**')
  await owner.close()

  // =========================================================================
  // 3. OPERATOR ROLE (task:operate assigned_only, asset:operate):
  //    Sees own task & can add notes, does NOT see ownerTask
  // =========================================================================
  const op = await browser.newPage({ viewport: { width: 1280, height: 900 }, locale: 'zh-CN' })
  op.setDefaultTimeout(12000)
  await login(op, 'operator')
  const opCalRes = responseFor(op, 'GET', '/calendar')
  await nav(op, 'calendar')
  await assertOk(op, await opCalRes, 'operator calendar load')
  const opWeekRes = responseFor(op, 'GET', '/calendar')
  await op.getByTestId('calendar-view-week-btn').click()
  await assertOk(op, await opWeekRes, 'operator calendar week view')
  await op.getByTestId('calendar-add-note-btn').waitFor()
  await op.getByTestId(`calendar-event-TASK-${operatorTask.id}`).waitFor()
  assert.equal(await op.getByTestId(`calendar-event-TASK-${ownerTask.id}`).count(), 0, 'assigned_only must hide owner task')
  await op.close()

  // =========================================================================
  // 4. VIEWER ROLE (task:read scope=all, asset:read, no operate perms):
  //    Calendar loads 200 with events, Add/Edit/Delete controls hidden
  // =========================================================================
  const viewer = await browser.newPage({ viewport: { width: 1280, height: 900 }, locale: 'zh-CN' })
  viewer.setDefaultTimeout(12000)
  await login(viewer, 'viewer')
  const viewerCalRes = responseFor(viewer, 'GET', '/calendar')
  await nav(viewer, 'calendar')
  await assertOk(viewer, await viewerCalRes, 'viewer calendar load')
  const viewerWeekRes = responseFor(viewer, 'GET', '/calendar')
  await viewer.getByTestId('calendar-view-week-btn').click()
  await assertOk(viewer, await viewerWeekRes, 'viewer calendar week view')
  assert.equal(await viewer.getByTestId('calendar-add-note-btn').count(), 0, 'viewer must not see calendar add button')
  await viewer.getByTestId(`calendar-event-TASK-${ownerTask.id}`).waitFor()
  await viewer.getByTestId(`calendar-event-NOTE-${noteA.id}`).click()
  const viewerDetail = viewer.locator('.panel-dialog:visible').last()
  await viewerDetail.getByTestId('calendar-event-detail-body').waitFor()
  assert.equal(await viewerDetail.getByTestId('calendar-note-edit-btn').count(), 0, 'viewer must not see edit button')
  assert.equal(await viewerDetail.getByTestId('calendar-note-delete-btn').count(), 0, 'viewer must not see delete button')
  await viewer.close()

  console.log('通过 M6-B owner/operator/viewer 全角色日历、历史快照、存栏对账报表与 en-AU 日期本地化全链路验收')
}
