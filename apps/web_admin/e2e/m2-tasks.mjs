import assert from 'node:assert/strict'
import { join } from 'node:path'
import { capture } from './controls.mjs'

const origin = 'http://localhost:5173'
const nav = async (page, name) => {
  await page.getByTestId('nav-' + name).click()
  await page.waitForURL('**/ranch/' + name)
}
const dialog = page => page.locator('.panel-dialog:visible').last()
async function login(page, account) {
  await page.goto(origin + '/login')
  await page.getByTestId('login-account-field').locator('input').fill(account + '@example.test')
  await page.getByTestId('login-password-field').locator('input').fill('workspace-fixture-2026')
  await page.getByTestId('login-submit-btn').click()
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
  await current.getByTestId('task-title-input').fill(taskTitle)
  await current.getByTestId('task-category-select').selectOption('LIVESTOCK')
  const assignee = current.getByTestId('task-assignee-select')
  const options = await assignee.locator('option').evaluateAll(items => items.map(option => ({ value: option.value, label: option.textContent?.trim() ?? '' })))
  const operator = options.find(option => option.label === 'op***@example.test')
  assert(operator, 'operator should be selectable as an active member')
  await assignee.selectOption(operator.value)
  await current.getByTestId('task-planned-date-input').fill('2026-12-24')
  await current.getByTestId('task-planned-qty-input').fill('12')
  await current.getByTestId('task-qty-unit-input').fill('HEAD')
  await current.getByTestId('task-dialog-save-btn').click()
  await current.waitFor({ state: 'hidden' })
  await admin.getByTestId('task-row').filter({ hasText: taskTitle }).waitFor()

  await admin.getByTestId('task-create-btn').click()
  current = dialog(admin)
  await current.getByTestId('task-title-input').fill('M2 Admin Only Task')
  await current.getByTestId('task-dialog-save-btn').click()
  await current.waitFor({ state: 'hidden' })

  const worker = await browser.newPage({ viewport: { width: 1280, height: 900 }, locale: 'zh-CN' })
  worker.setDefaultTimeout(10000)
  await login(worker, 'operator')
  await nav(worker, 'tasks')
  const workerTask = worker.getByTestId('task-row').filter({ hasText: taskTitle })
  await workerTask.waitFor()
  assert.equal(await worker.getByTestId('task-row').filter({ hasText: 'M2 Admin Only Task' }).count(), 0, 'assigned_only must hide unassigned tasks')
  await workerTask.getByTestId(/^task-detail-/).click()
  current = dialog(worker)
  await current.getByTestId('task-actual-qty-input').fill('11')
  await current.getByTestId('task-add-cost-btn').click()
  await current.getByTestId('task-cost-name-0').fill('Drench')
  await current.getByTestId('task-cost-qty-0').fill('2')
  await current.getByTestId('task-cost-unit-0').fill('L')
  await current.getByTestId('task-cost-unit-cost-0').fill('8.50')
  await current.getByTestId('task-cost-total-0').fill('17')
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
