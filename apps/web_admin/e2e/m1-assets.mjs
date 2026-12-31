import assert from 'node:assert/strict'
import { join } from 'node:path'
import { capture, fillInputByTestId, selectOptionByTestId } from './controls.mjs'

const origin = () => process.env.MOXTON_WEB_ORIGIN || 'http://localhost:5173'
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

export async function checkM1Assets({ browser, output }) {
  const owner = await browser.newPage({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN' })
  owner.setDefaultTimeout(9000)
  await login(owner, 'owner')
  await owner.getByTestId('nav-livestock').click()
  await owner.waitForURL('**/ranch/livestock')
  await owner.getByTestId('livestock-view-table-btn').click()
  await owner.getByTestId('livestock-add-flock-btn').click()
  let drawer = owner.locator('.panel-dialog:visible').last()
  await fillInputByTestId(drawer, 'flock-number-input', 'M1-WEB-01')
  await fillInputByTestId(drawer, 'flock-name-input', 'M1 Web Flock')
  await drawer.getByTestId('flock-breed-select').click()
  await owner.getByTestId('flock-breed-input').fill('Merino')
  await owner.getByTestId('flock-breed-input').press('Enter')
  await fillInputByTestId(drawer, 'flock-quantity-input', '200')
  await drawer.getByTestId('flock-drawer-submit-btn').click()
  await drawer.waitFor({ state: 'hidden' })
  const flock = owner.getByTestId(/^flock-row-/).filter({ hasText: 'M1 Web Flock' })
  await flock.waitFor()
  const flockId = (await flock.getAttribute('data-testid')).slice('flock-row-'.length)
  await owner.getByTestId('flock-movement-audit-' + flockId).click()
  drawer = owner.locator('.panel-dialog:visible').last()
  await drawer.getByTestId('flock-new-movement-btn').click()
  const movementDrawer = owner.locator('.panel-dialog:visible').last()
  await fillInputByTestId(movementDrawer, 'movement-delta-input', '2')
  const movementRequest = owner.waitForResponse(response =>
    response.request().method() === 'POST' && new URL(response.url()).pathname.endsWith('/movements'),
  )
  await movementDrawer.getByTestId('movement-submit-btn').click()
  await movementDrawer.waitFor({ state: 'hidden' })
  assert.equal((await movementRequest).status(), 201)
  await owner.getByTestId('flock-movement-audit-' + flockId).click()
  drawer = owner.locator('.panel-dialog:visible').last()
  await drawer.getByText('出生', { exact: true }).waitFor()
  await drawer.getByTestId('panel-dialog-close-btn').click()

  await owner.getByTestId('nav-assets').click()
  await owner.waitForURL('**/ranch/assets')
  await owner.getByTestId('asset-view-table-btn').click()
  await owner.getByTestId('asset-create-btn').click()
  drawer = owner.locator('.panel-dialog:visible').last()
  await fillInputByTestId(drawer, 'asset-name-input', 'M1 Web Utility')
  await selectOptionByTestId(owner, drawer, 'asset-group-select', '车辆')
  await fillInputByTestId(drawer, 'asset-identifier-input', 'WEB-UTE-01')
  await fillInputByTestId(drawer, 'asset-purchase-cost-input', '24500')
  await drawer.getByTestId('asset-drawer-submit-btn').click()
  await drawer.waitFor({ state: 'hidden' })
  const assetRow = owner.getByTestId(/^asset-row-/).filter({ hasText: 'M1 Web Utility' })
  await assetRow.waitFor()
  assert.match(await assetRow.innerText(), /24,500/)
  const assetId = await assetRow.getAttribute('data-testid').then(value => value.slice('asset-row-'.length))
  await owner.getByTestId('asset-report-' + assetId).click()
  const issueDrawer = owner.locator('.panel-dialog:visible').last()
  await fillInputByTestId(issueDrawer, 'asset-issue-notes-input', 'Playwright field repair')
  await issueDrawer.getByTestId('asset-issue-submit-btn').click()
  await issueDrawer.waitFor({ state: 'hidden' })
  await assetRow.waitFor()
  await capture(owner, join(output, 'm1-fixed-assets-owner.png'))

  const manager = await browser.newPage({ viewport: { width: 1280, height: 900 }, locale: 'zh-CN' })
  manager.setDefaultTimeout(9000)
  await login(manager, 'manager')
  const responsePromise = manager.waitForResponse(response =>
    response.request().method() === 'GET' && new URL(response.url()).pathname.endsWith('/fixed-assets'),
  )
  await manager.getByTestId('nav-assets').click()
  await manager.waitForURL('**/ranch/assets')
  await manager.getByTestId('asset-view-table-btn').click()
  await manager.getByTestId(/^asset-row-/).filter({ hasText: 'M1 Web Utility' }).waitFor()
  const response = await responsePromise
  const items = await response.json()
  const protectedAsset = items.find(item => item.name === 'M1 Web Utility')
  assert(protectedAsset)
  assert.equal(Object.hasOwn(protectedAsset, 'purchase_cost'), false)
  assert.equal(await manager.getByText('24,500', { exact: false }).count(), 0)
  await capture(manager, join(output, 'm1-fixed-assets-redacted.png'))
  console.log('通过 M1 固定资产创建、现场报修和敏感采购成本脱敏')
  await manager.close()

  await owner.getByTestId('nav-camera').click()
  await owner.waitForURL('**/ranch/camera')
  const session = owner.locator('tbody tr').filter({ hasText: '#27' }).first()
  await session.getByTestId('camera-confirm-count-27').click()
  let countDialog = owner.locator('.panel-dialog:visible').last()
  await selectOptionByTestId(owner, countDialog, 'camera-confirm-flock-select', 'M1 Web Flock · M1-WEB-01')
  const countRequest = owner.waitForResponse(response =>
    response.request().method() === 'POST' && new URL(response.url()).pathname.endsWith('/movements'),
  )
  await countDialog.getByTestId('camera-confirm-count-submit-btn').click()
  await countDialog.waitFor({ state: 'hidden' })
  assert.equal((await countRequest).status(), 201)
  await session.getByTestId('camera-confirm-count-27').click()
  countDialog = owner.locator('.panel-dialog:visible').last()
  await selectOptionByTestId(owner, countDialog, 'camera-confirm-flock-select', 'M1 Web Flock · M1-WEB-01')
  const duplicateRequest = owner.waitForResponse(response =>
    response.request().method() === 'POST' && new URL(response.url()).pathname.endsWith('/movements'),
  )
  await countDialog.getByTestId('camera-confirm-count-submit-btn').click()
  const duplicate = await duplicateRequest
  assert.equal(duplicate.status(), 409)
  await countDialog.getByRole('alert').waitFor()
  await capture(owner, join(output, 'm1-camera-duplicate.png'))
  console.log('通过 M1 畜群异动、AI 计数仪确认和重复确认冲突提示')
  await owner.close()
}
