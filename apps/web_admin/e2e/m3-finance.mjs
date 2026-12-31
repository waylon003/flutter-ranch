import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { capture, fillInputByTestId, selectOptionByTestId } from './controls.mjs'

const origin = () => process.env.MOXTON_WEB_ORIGIN || 'http://localhost:5173'
const nav = async (page, key) => {
  await page.getByTestId('nav-' + key).click()
  await page.waitForURL('**/ranch/' + key)
}
const login = async (page, account) => {
  await page.goto(origin() + '/login')
  await page.getByTestId('login-account-field').locator('input').fill(account + '@example.test')
  await page.getByTestId('login-password-field').locator('input').fill('workspace-fixture-2026')
  const response = page.waitForResponse(request => new URL(request.url()).pathname.endsWith('/auth/sessions'))
  await page.getByTestId('login-submit-btn').click()
  const result = await response
  if (result.status() === 400 && (await result.json()).code === 'LEGAL_VERSION_REQUIRED') {
    await page.getByTestId('login-legal-accept').check()
    const retry = page.waitForResponse(request => new URL(request.url()).pathname.endsWith('/auth/sessions'))
    await page.getByTestId('login-submit-btn').click()
    const retried = await retry
    if (!retried.ok()) throw new Error(`login failed: HTTP ${retried.status()} ${JSON.stringify(await retried.json())}`)
  } else if (!result.ok()) {
    const errors = await page.locator('[role="alert"]:visible').allTextContents()
    throw new Error(`login failed: HTTP ${result.status()} ${JSON.stringify(errors)}`)
  }
  await page.waitForURL('**/ranch/overview')
}
const responseFor = (page, method, suffix) => page.waitForResponse(response =>
  response.request().method() === method && new URL(response.url()).pathname.endsWith(suffix),
)

async function downloadCsv(page, method, path, button) {
  const [file, response] = await Promise.all([
    page.waitForEvent('download'),
    responseFor(page, method, path),
    page.getByTestId(button).click(),
  ])
  assert.equal(response.status(), 200)
  const batch = response.headers()['x-export-batch-id']
  assert.ok(batch && file.suggestedFilename().includes(batch))
  const bytes = await readFile(await file.path())
  assert.equal(bytes.subarray(0, 3).toString('hex'), 'efbbbf')
  return { batch, csv: bytes.subarray(3).toString('utf8'), url: new URL(response.url()) }
}

export async function checkM3Finance({ browser, output }) {
  const pages = []
  const responses = []
  const errors = []
  function observe(page) {
    pages.push(page)
    page.on('console', msg => { if (msg.type() === 'error') errors.push(new URL(msg.location().url || origin()).pathname + ' ' + msg.text()) })
    page.on('pageerror', err => errors.push(err.message))
    page.on('response', response => {
      const path = new URL(response.url()).pathname
      if (path.includes('/api/') || !response.ok()) responses.push(response.request().method() + ' ' + path + ' ' + response.status())
    })
  }
  try {
    await runFinance(browser, output, observe)
    assert.deepEqual(errors, [])
    console.log('财务验收通过，含税及净额录入、编辑、Ex-GST、三种 CSV、撤销和脱敏均正常，控制台错误为 0')
  } catch (err) {
    console.error('相关接口', responses.filter(line => !line.endsWith(' 200') || line.includes('/finance/')).slice(-60), '控制台', errors)
    for (const page of pages) {
      console.error('页面错误', await page.locator('[role="alert"]:visible, .n-message:visible, .alert:visible').allTextContents())
    }
    throw err
  } finally {
    await Promise.all(pages.map(page => page.close()))
  }
}

async function checkToggles(page, testId, path) {
  const toggle = page.getByTestId(testId)
  for (const active of [false, true]) {
    const response = responseFor(page, 'PATCH', path)
    await toggle.click()
    const result = await response
    assert.equal(result.status(), 200)
    assert.deepEqual(result.request().postDataJSON(), { is_active: active })
    assert.equal((await result.json()).is_active, active)
    assert.equal(await toggle.getAttribute('aria-checked'), String(active))
  }
}

async function runFinance(browser, output, observe) {
  const owner = await browser.newPage({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN' })
  observe(owner)
  owner.setDefaultTimeout(10000)
  await login(owner, 'owner')

  await nav(owner, 'enterprises')
  await owner.getByTestId('enterprise-create-btn').click()
  const enterpriseDrawer = owner.locator('.panel-dialog:visible').last()
  await fillInputByTestId(enterpriseDrawer, 'enterprise-name-input', 'M3 Finance Enterprise')
  const category = owner.getByTestId('enterprise-category-select')
  const unit = owner.getByTestId('enterprise-unit-select')
  for (const [code, expected] of [['CATTLE','头数'],['CROP','公顷'],['FODDER','公顷'],['PASTURE','公顷'],['OVERHEAD','不适用'],['SHEEP','头数']]) {
    await category.click()
    await owner.getByTestId('enterprise-category-select-option-' + code).click()
    assert.equal((await unit.innerText()).trim(), expected)
  }
  await unit.click()
  await owner.getByTestId('enterprise-unit-select-option-DSE').click()
  const createEnterprise = responseFor(owner, 'POST', '/enterprises')
  await enterpriseDrawer.getByTestId('enterprise-drawer-submit-btn').click()
  const enterprise = await (await createEnterprise).json()
  assert.equal(enterprise.unit_basis, 'DSE')
  await enterpriseDrawer.waitFor({ state: 'hidden' })
  await checkToggles(owner, 'enterprise-active-' + enterprise.id, '/enterprises/' + enterprise.id)
  await owner.getByTestId('enterprise-edit-' + enterprise.id).click()
  assert.match(await unit.innerText(), /DSE（标准羊单位）/)
  await owner.getByTestId('panel-dialog-cancel-btn').click()
  await enterpriseDrawer.waitFor({ state: 'hidden' })
  await nav(owner, 'finance')
  await owner.getByTestId('finance-tab-budget').click()
  await owner.getByTestId('finance-apply-livestock-template-btn').waitFor()
  const templateAccounts = responseFor(owner, 'GET', '/finance/accounts')
  const templateResponse = responseFor(owner, 'POST', '/finance/templates/apply')
  await owner.getByTestId('finance-apply-livestock-template-btn').click()
  const applied = await templateResponse
  assert.equal(applied.status(), 201)
  const chart = await (await templateAccounts).json()
  const expense = chart.find(a => a.account_code === '51041')
  const wages = chart.find(a => a.account_code === '65010')
  assert.equal(expense.default_tax_code, 'GST_10')
  assert.equal(wages.default_tax_code, 'BAS_EXCLUDED')
  await owner.getByTestId('finance-tab-accounts').click()
  await owner.getByTestId('finance-account-show-inactive').click()
  await checkToggles(owner, 'finance-account-active-' + expense.id, '/finance/accounts/' + expense.id)
  assert.match(await owner.getByTestId('finance-account-row-' + wages.id).innerText(), /BAS Excluded/)
  await owner.getByTestId('finance-tab-budget').click()
  await owner.getByTestId('finance-create-plan-btn').click()
  const planDrawer = owner.locator('.panel-dialog:visible').last()
  await fillInputByTestId(planDrawer, 'finance-plan-name-input', 'M3 E2E Budget Plan')
  const createPlanResponse = responseFor(owner, 'POST', '/finance/plans')
  await planDrawer.getByTestId('finance-plan-submit-btn').click()
  await planDrawer.waitFor({ state: 'hidden' })
  const plan = await (await createPlanResponse).json()

  await owner.getByTestId('finance-budget-add-line-btn').click()
  const lineDrawer = owner.locator('.panel-dialog:visible').last()
  await selectOptionByTestId(owner, lineDrawer, 'finance-line-account-select', '51041')
  await lineDrawer.getByTestId('finance-line-mode-driver').click()
  await fillInputByTestId(lineDrawer, 'finance-driver-param-headcount', '10')
  await fillInputByTestId(lineDrawer, 'finance-driver-param-times', '1')
  await fillInputByTestId(lineDrawer, 'finance-driver-param-ratio', '1')
  await fillInputByTestId(lineDrawer, 'finance-driver-param-unit_price', '20')
  const saveLinesResponse = responseFor(owner, 'PUT', `/finance/plans/${plan.id}/lines`)
  await lineDrawer.getByTestId('finance-line-submit-btn').click()
  await lineDrawer.waitFor({ state: 'hidden' })
  const savedLines = await (await saveLinesResponse).json()
  assert.equal(savedLines.lines[0].calc_mode, 'DRIVER')
  assert.equal(savedLines.lines[0].driver_type, 'PER_HEAD_TREATMENT')

  await owner.getByTestId('finance-tab-transactions').click()
  await owner.getByTestId('finance-create-tx-btn').click()
  const txDrawer = owner.locator('.panel-dialog:visible').last()
  await fillInputByTestId(txDrawer, 'finance-tx-amount-input', '32.50')
  await fillInputByTestId(txDrawer, 'finance-tx-description-input', 'M3 pending expense')
  const createTransaction = responseFor(owner, 'POST', '/finance/transactions')
  await txDrawer.getByTestId('finance-tx-create-submit-btn').click()
  await txDrawer.waitFor({ state: 'hidden' })
  const transaction = await (await createTransaction).json()
  const transactionId = transaction.id

  const manager = await browser.newPage({ viewport: { width: 1280, height: 900 }, locale: 'zh-CN' })
  observe(manager)
  manager.setDefaultTimeout(10000)
  await login(manager, 'manager')
  const accountsResponse = responseFor(manager, 'GET', '/finance/accounts')
  await nav(manager, 'finance')
  const accounts = await (await accountsResponse).json()
  await manager.getByTestId('finance-tab-accounts').click()
  await manager.getByTestId('finance-account-row-' + expense.id).waitFor()
  assert.equal(await manager.getByTestId('finance-account-active-' + expense.id).count(), 0)
  await manager.getByTestId('finance-tab-transactions').click()
  assert.equal(accounts.some(account => account.section === 'LABOUR'), false)
  const reviewResponse = responseFor(manager, 'POST', `/finance/transactions/${transactionId}/review`)
  await manager.getByTestId('finance-tx-review-' + transactionId).click()
  const reviewDrawer = manager.locator('.panel-dialog:visible').last()
  await selectOptionByTestId(manager, reviewDrawer, 'finance-review-account-select', '51041')
  await reviewDrawer.getByTestId('finance-review-confirm-btn').click()
  await reviewDrawer.waitFor({ state: 'hidden' })
  assert.equal((await reviewResponse).status(), 200)

  await manager.getByTestId('finance-tab-bva').click()
  await manager.getByTestId('finance-bva-chart-card').waitFor()
  await manager.getByTestId('finance-bva-row-DIRECT_COST').waitFor()
  const directCost = await manager.getByTestId('finance-bva-row-DIRECT_COST').innerText()
  assert.match(directCost, /29\.55/)
  assert.equal(await manager.getByTestId('finance-bva-row-LABOUR').count(), 0)
  assert.equal(await manager.getByTestId('finance-kpi-operating-net').count(), 0)
  await capture(manager, join(output, 'm3-finance-sensitive-redacted.png'))
  await manager.getByTestId('finance-bva-cash-only-toggle').click()
  const bva = await downloadCsv(manager, 'GET', '/finance/exports/bva', 'finance-bva-export-btn')
  assert.equal(bva.url.searchParams.get('cash_only'), 'true')
  assert.equal(bva.url.searchParams.get('plan_id'), plan.id)
  assert.match(bva.csv, /Actual \(Ex-GST\)/)
  assert.match(bva.csv, /,29\.55,/)
  assert.doesNotMatch(bva.csv, /LABOUR|operating_net/)
  await manager.getByTestId('finance-tab-transactions').click()
  await manager.getByTestId('finance-tx-export-btn').click()
  await manager.getByTestId('finance-export-privacy').waitFor()
  await manager.getByTestId('finance-export-close-btn').click()

  for (const inclusive of [true, false]) {
    await owner.getByTestId('finance-create-tx-btn').click()
    await selectOptionByTestId(owner, owner, 'finance-tx-account-select', '51041')
    assert.match(await owner.getByTestId('finance-tx-tax-select').innerText(), /GST 10%/)
    if (!inclusive) await owner.getByTestId('finance-tx-inclusive-toggle').click()
    await fillInputByTestId(owner, 'finance-tx-amount-input', inclusive ? '110' : '100.05')
    await fillInputByTestId(owner, 'finance-tx-counterparty-input', '=Supplier')
    await fillInputByTestId(owner, 'finance-tx-invoice-input', inclusive ? 'INV1' : 'INV2')
    const preview = await owner.getByTestId('finance-tx-tax-preview').innerText()
    assert.match(preview, inclusive ? /110\.00/ : /110\.06/)
    if (!inclusive) await capture(owner, join(output, 'm3-finance-gst-preview.png'))
    const created = responseFor(owner, 'POST', '/finance/transactions')
    await owner.getByTestId('finance-tx-create-submit-btn').click()
    const tx = await (await created).json()
    assert.equal(tx.tax_inclusive, inclusive)
    assert.equal(tx.gst_amount, inclusive ? 10 : 10.01)
    assert.equal(tx.amount, inclusive ? 110 : 110.06)
    const path = '/finance/transactions/' + tx.id
    await owner.getByTestId('finance-tx-review-' + tx.id).click()
    if (!inclusive) {
      await owner.getByTestId('finance-tx-edit-btn').click()
      await fillInputByTestId(owner, 'finance-tx-description-input', 'GST review')
      const updated = responseFor(owner, 'PATCH', path)
      await owner.getByTestId('finance-tx-create-submit-btn').click()
      assert.equal((await (await updated).json()).amount, 110.06)
      await owner.getByTestId('finance-tx-review-' + tx.id).click()
    }
    const reviewed = responseFor(owner, 'POST', path + '/review')
    await owner.getByTestId('finance-review-confirm-btn').click()
    assert.equal((await reviewed).status(), 200)
  }

  const exportPath = '/finance/exports/transactions'
  await owner.getByTestId('finance-tx-export-btn').click()
  const general = await downloadCsv(owner, 'POST', exportPath, 'finance-export-submit-btn')
  assert.match(general.csv, /'=Supplier,INV2,MANUAL,GST_10,100\.05,10\.01,110\.06/)
  assert.ok(general.csv.includes(general.batch))
  await owner.getByTestId('finance-tx-export-btn').click()
  const empty = await downloadCsv(owner, 'POST', exportPath, 'finance-export-submit-btn')
  assert.equal(empty.csv.trim().split('\n').length, 1)
  await owner.getByTestId('finance-tx-export-btn').click()
  await owner.getByTestId('finance-export-history-btn').click()
  const revertBtn = owner.getByTestId('finance-batch-revert-' + general.batch)
  await revertBtn.waitFor()
  await capture(owner, join(output, 'm3-finance-export-history.png'))
  const reverted = responseFor(owner, 'POST', '/finance/export-batches/' + general.batch + '/revert')
  await revertBtn.click()
  assert.ok((await (await reverted).json()).reverted_at)
  await owner.getByTestId('finance-export-format-select').click()
  await owner.getByTestId('finance-export-format-select-option-XERO_CSV').click()
  const refreshed = responseFor(owner, 'GET', '/finance/transactions')
  const xero = await downloadCsv(owner, 'POST', exportPath, 'finance-export-submit-btn')
  assert.match(xero.csv, /GST on Expenses,10\.01,Enterprise/)
  assert.match(xero.csv, /'=Supplier/)
  assert.equal(xero.csv.trim().split('\n').length, 4)
  const exported = await (await refreshed).json()
  assert.ok(exported.every(tx => tx.export_batch_id === xero.batch))
  await owner.getByTestId('locale-toggle-btn').click()
  await owner.getByTestId('finance-tx-export-filter').click()
  await owner.getByTestId('finance-tx-export-filter-option-exported').click()
  assert.match(await owner.getByTestId('finance-tx-row-' + transactionId).innerText(), /Exported/)
  await capture(owner, join(output, 'm3-finance-transactions-en.png'))
  await owner.getByTestId('finance-tx-export-filter').click()
  await owner.getByTestId('finance-tx-export-filter-option-unexported').click()
  await owner.getByTestId('finance-tx-row-' + transactionId).waitFor({ state: 'hidden' })
}
