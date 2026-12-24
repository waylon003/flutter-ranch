import assert from 'node:assert/strict'
import { join } from 'node:path'
import { capture, fillInputByTestId, select, selectOptionByTestId } from './controls.mjs'

const origin = 'http://localhost:5173'
const button = (root, name) => root.getByRole('button', { name, exact: true })
const dialog = page => page.locator('.panel-dialog:visible').last()
const click = (root, name) => button(root, name).click()
const row = (page, name) => page.locator('tbody tr').filter({ hasText: name }).first()
const nav = async (page, name) => {
  await page.getByTestId('nav-' + name).click()
  await page.waitForURL('**/ranch/' + name)
}
const submit = async (page, name = '保存') => {
  const current = dialog(page)
  await click(current, name)
  await current.waitFor({ state: 'hidden' })
}
const api = (page, method, suffix) =>
  page.waitForResponse(
    response => response.request().method() === method && new URL(response.url()).pathname.endsWith(suffix),
  )

async function login(page, account) {
  await page.goto(origin + '/login')
  await page.locator('#account').fill(account + '@example.test')
  await page.locator('#password').fill('workspace-fixture-2026')
  await click(page, '登录')
  await page.waitForURL('**/ranch/overview')
}

export async function checkM1Assets({ browser, output }) {
  const owner = await browser.newPage({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN' })
  owner.setDefaultTimeout(9000)
  await login(owner, 'owner')
  await nav(owner, 'livestock')
  await owner.getByTestId('livestock-view-table-btn').click()
  const flock = dialog(owner)
  await owner.getByTestId('livestock-add-flock-btn').click()
  await fillInputByTestId(flock, 'flock-number-input', 'M1-WEB-01')
  await fillInputByTestId(flock, 'flock-name-input', 'M1 Web Flock')
  await fillInputByTestId(flock, 'flock-breed-input', 'Merino')
  await fillInputByTestId(flock, 'flock-quantity-input', '200')
  await submit(owner)
  const flockRow = row(owner, 'M1 Web Flock')
  await click(flockRow, '异动审计')
  await click(dialog(owner), '登记异动')
  await fillInputByTestId(dialog(owner), 'movement-delta-input', '2')
  await submit(owner)
  await row(owner, 'M1 Web Flock').waitFor()
  await click(row(owner, 'M1 Web Flock'), '异动审计')
  await row(owner, '出生').waitFor()
  await owner.keyboard.press('Escape')

  await nav(owner, 'assets')
  await owner.getByTestId('asset-view-table-btn').click()
  await owner.getByTestId('asset-create-btn').click()
  await fillInputByTestId(dialog(owner), 'asset-name-input', 'M1 Web Utility')
  await selectOptionByTestId(owner, dialog(owner), 'asset-group-select', '车辆')
  await fillInputByTestId(dialog(owner), 'asset-identifier-input', 'WEB-UTE-01')
  await fillInputByTestId(dialog(owner), 'asset-purchase-cost-input', '24500')
  await submit(owner)
  const asset = row(owner, 'M1 Web Utility')
  assert.match(await asset.innerText(), /24,500/)
  await click(asset, '现场报修')
  await fillInputByTestId(dialog(owner), 'asset-issue-notes-input', 'Playwright field repair')
  await submit(owner, '现场报修')
  await assert.doesNotReject(() => asset.getByText('故障', { exact: true }).waitFor())
  await capture(owner, join(output, 'm1-fixed-assets-owner.png'))

  const manager = await browser.newPage({ viewport: { width: 1280, height: 900 }, locale: 'zh-CN' })
  manager.setDefaultTimeout(9000)
  await login(manager, 'manager')
  const responsePromise = api(manager, 'GET', '/fixed-assets')
  await nav(manager, 'assets')
  await manager.getByTestId('asset-view-table-btn').click()
  await row(manager, 'M1 Web Utility').waitFor()
  const response = await responsePromise
  const items = await response.json()
  const protectedAsset = items.find(item => item.name === 'M1 Web Utility')
  assert(protectedAsset)
  assert.equal(Object.hasOwn(protectedAsset, 'purchase_cost'), false)
  assert.equal(await manager.getByText('24,500', { exact: false }).count(), 0)
  await capture(manager, join(output, 'm1-fixed-assets-redacted.png'))
  await manager.close()

  await nav(owner, 'camera')
  const session = row(owner, '#27')
  await session.waitFor()
  await click(session, '确认盘点')
  await select(owner, dialog(owner), '羊群', 'M1 Web Flock · M1-WEB-01')
  await submit(owner, '确认盘点')
  await click(session, '确认盘点')
  await click(dialog(owner), '确认盘点')
  await dialog(owner).getByRole('alert').getByText('该数羊场次已确认，存栏没有重复更新。').waitFor()
  await capture(owner, join(output, 'm1-camera-duplicate.png'))
  console.log('通过真实浏览器 M1 固定资产创建、采购成本脱敏、畜群异动及数羊仪重复确认')
  await owner.close()
}
