import assert from 'node:assert/strict'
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
    await page.locator('#accept').check()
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

export async function checkM3Finance({ browser, output }) {
  const owner = await browser.newPage({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN' })
  owner.setDefaultTimeout(10000)
  await login(owner, 'owner')

  await nav(owner, 'enterprises')
  await owner.getByTestId('enterprise-create-btn').click()
  const enterpriseDrawer = owner.locator('.panel-dialog:visible').last()
  await fillInputByTestId(enterpriseDrawer, 'enterprise-name-input', 'M3 Finance Enterprise')
  await enterpriseDrawer.getByTestId('enterprise-drawer-submit-btn').click()
  await enterpriseDrawer.waitFor({ state: 'hidden' })
  await nav(owner, 'finance')
  await owner.getByTestId('finance-tab-budget').click()
  const templateResponse = responseFor(owner, 'POST', '/finance/templates/apply')
  await owner.getByTestId('finance-apply-livestock-template-btn').click()
  const applied = await templateResponse
  assert.equal(applied.status(), 201)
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
  manager.setDefaultTimeout(10000)
  await login(manager, 'manager')
  const accountsResponse = responseFor(manager, 'GET', '/finance/accounts')
  await nav(manager, 'finance')
  const accounts = await (await accountsResponse).json()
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
  assert.match(directCost, /32\.50/)
  assert.equal(await manager.getByTestId('finance-bva-row-LABOUR').count(), 0)
  assert.equal(await manager.getByTestId('finance-kpi-operating-net').count(), 0)
  await capture(manager, join(output, 'm3-finance-sensitive-redacted.png'))
  console.log('通过 M3 财务定向验收：应用澳洲模板、保存驱动预算、补科目确认流水、BvA 展示及敏感字段脱敏')
  await Promise.all([owner.close(), manager.close()])
}
