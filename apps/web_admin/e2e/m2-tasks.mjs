import assert from 'node:assert/strict'
import { join } from 'node:path'
import { capture, fillDateByTestId, fillInputByTestId, selectOptionByTestId } from './controls.mjs'

const origin = () => process.env.MOXTON_WEB_ORIGIN || 'http://localhost:5173'
const nav = async (page, name) => {
  await page.getByTestId('nav-' + name).click()
  await page.waitForURL('**/ranch/' + name)
}
const dialog = page => page.locator('.panel-dialog:visible').last()
async function login(page, account) {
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

export async function checkM2Tasks({ browser, output }) {
  const admin = await browser.newPage({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN' })
  admin.setDefaultTimeout(10000)
  await login(admin, 'manager')
  await nav(admin, 'tasks')
  await admin.getByTestId('task-create-btn').click()
  let current = dialog(admin)
  const taskTitle = 'M2 Assigned Field Task'
  await fillInputByTestId(current, 'task-title-input', taskTitle)
  await selectOptionByTestId(admin, current, 'task-category-select', '畜牧作业')
  await selectOptionByTestId(admin, current, 'task-assignee-select', 'op***@example.test')
  await fillDateByTestId(current, 'task-planned-date-input', '2026-12-24')
  await fillInputByTestId(current, 'task-planned-qty-input', '12')
  await current.getByTestId('task-qty-unit-select').click()
  await admin.getByTestId('task-qty-unit-input').fill('head')
  await admin.getByTestId('task-qty-unit-input').press('Enter')
  await admin.getByTestId('task-activity-code-select').click()
  await admin.getByTestId('task-activity-code-option-DRENCHING').click()
  await admin.getByTestId('task-template-save-btn').click()
  const createTemplate = admin.waitForResponse(res => res.request().method() === 'POST' && res.url().endsWith('/task-templates'))
  await admin.getByTestId('task-template-submit-btn').click()
  const result = await createTemplate
  assert.equal(result.status(), 201)
  const saved = await result.json()
  assert.equal(saved.activity_code, 'DRENCHING')
  assert.equal(saved.default_qty_unit, 'head')
  assert.equal(saved.title, taskTitle)
  await admin.getByTestId('task-template-custom-' + saved.id).waitFor()
  await current.getByTestId('task-dialog-save-btn').click()
  await current.waitFor({ state: 'hidden' })
  await admin.getByTestId('task-row').filter({ hasText: taskTitle }).waitFor()

  await admin.getByTestId('task-create-btn').click()
  current = dialog(admin)
  await admin.getByTestId('task-template-custom-' + saved.id).click()
  assert.equal(await admin.getByTestId('task-title-input').inputValue(), taskTitle)
  assert.equal((await admin.getByTestId('task-qty-unit-select').innerText()).trim(), 'head（头）')
  await fillInputByTestId(current, 'task-title-input', 'M2 Admin Only Task')
  await current.getByTestId('task-dialog-save-btn').click()
  await current.waitFor({ state: 'hidden' })

  const worker = await browser.newPage({ viewport: { width: 1280, height: 900 }, locale: 'zh-CN' })
  worker.setDefaultTimeout(10000)
  await login(worker, 'operator')
  await nav(worker, 'tasks')
  const workerTask = worker.getByTestId('task-row').filter({ hasText: taskTitle })
  await workerTask.waitFor()
  assert.equal(await worker.getByTestId('task-create-btn').count(), 0)
  assert.equal(await worker.getByTestId('task-row').filter({ hasText: 'M2 Admin Only Task' }).count(), 0, 'assigned_only must hide unassigned tasks')
  await workerTask.getByTestId(/^task-detail-/).click()
  current = dialog(worker)
  await fillInputByTestId(current, 'task-actual-qty-input', '11')
  await current.getByTestId('task-add-cost-btn').click()
  await fillInputByTestId(current, 'task-cost-name-0', 'Drench')
  await fillInputByTestId(current, 'task-cost-qty-0', '2')
  await fillInputByTestId(current, 'task-cost-unit-0', 'L')
  await fillInputByTestId(current, 'task-cost-unit-cost-0', '8.50')
  await fillInputByTestId(current, 'task-cost-total-0', '17')
  await current.getByTestId('task-complete-btn').click()
  await current.getByText('此任务已完工。耗材明细已锁定，可供复核。').waitFor()
  await current.getByTestId('task-detail-close-btn').click()

  await admin.reload()
  await admin.getByTestId('nav-tasks').waitFor()
  const adminTask = admin.getByTestId('task-row').filter({ hasText: taskTitle })
  await adminTask.getByText('已完工', { exact: true }).waitFor()
  await adminTask.getByTestId(/^task-detail-/).click()
  current = dialog(admin)
  await current.getByText('已完工', { exact: true }).waitFor()
  assert.equal(await current.getByTestId('task-actual-qty-input').inputValue(), '11')
  assert.equal(await current.getByTestId('task-cost-name-0').inputValue(), 'Drench')
  assert.equal(await current.getByTestId('task-cost-total-0').inputValue(), '17')
  await capture(admin, join(output, 'm2-task-completed-review.png'))
  console.log('通过定向 M2 任务冒烟：管理员派单、assigned_only 工人完工录入费用、管理员复核')
  await Promise.all([admin.close(), worker.close()])
}
