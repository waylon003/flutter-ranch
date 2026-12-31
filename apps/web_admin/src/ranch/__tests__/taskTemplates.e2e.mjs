// 先在 apps/web_admin 运行 pnpm build，再运行 node src/ranch/__tests__/taskTemplates.e2e.mjs
import assert from 'node:assert/strict'
import { chromium } from 'playwright'
import { preview } from 'vite'
import { taskTemplates } from '../taskTemplates.ts'
import { ranchEn, ranchZh } from '../translations.ts'

const ranch = { id: 'farm', name: 'Hill Farm', time_zone: 'Pacific/Auckland', longitude: 149.12, latitude: -35.27 }
const zone = {
  id: 'north', name: 'North', land_use: 'PASTURE', area_ha: 40, version: 1,
  boundary_geojson: { type: 'Polygon', coordinates: [[
    [149.11, -35.27], [149.12, -35.27], [149.12, -35.28], [149.11, -35.28], [149.11, -35.27],
  ]] },
}
const perms = {
  task: { level: 'admin', scope: 'all' }, asset: { level: 'admin' },
  finance: { level: 'read', sensitive: true }, iot: { level: 'read' },
}
const templates = []
const tasks = []
const inventories = []
const data = {
  me: { id: 'u', active_ranch_id: ranch.id, display_name: 'Owner' },
  ranches: [{ ranch, role: 'owner', effective_perms: perms }],
  zones: [zone], tasks, inventories, 'task-templates': templates, 'map-summary': null,
  flocks: [{ id: 'mob', name: 'Ewes', number: 'M1', quantity: 10, zone_id: zone.id, status: 'active', health_status: 'unknown', breed: 'Merino', flock_type: 'breeding', species: 'SHEEP' }],
}
const posts = []
const statuses = []
const errors = []
let completion
let inventoryReads = 0
const server = await preview({ preview: { host: '127.0.0.1', port: 0 }, logLevel: 'error' })
const base = 'http://127.0.0.1:' + server.httpServer.address().port
const browser = await chromium.launch({ channel: 'chrome' })
const page = await browser.newPage({ viewport: { width: 1440, height: 950 } })
page.setDefaultTimeout(10000)
const id = key => page.getByTestId(key)
const click = key => id(key).click()
const fill = async (key, value) => {
  await id(key).fill(value)
  await id(key).blur()
}
const hidden = key => id(key).waitFor({ state: 'hidden' })
const tag = async (field, value, label = value) => {
  await click(field + '-select')
  await id(field + '-input').fill(value)
  await id(field + '-input').press('Enter')
  assert.equal((await id(field + '-select').innerText()).trim(), label)
}
const choose = async (field, value) => {
  await click(field)
  await click(field + '-option-' + value)
}
const clearSelect = async field => {
  const select = id(field)
  await select.hover()
  const box = await select.boundingBox()
  await select.click({ position: { x: box.width - 18, y: box.height / 2 } })
}
const quick = 'task-quick-inventory-'
const saveStock = async () => {
  const reads = inventoryReads
  await click(quick + 'submit-btn')
  await hidden(quick + 'form')
  await page.waitForFunction(() => !document.querySelector('[data-testid="task-add-inventory-btn"]')?.disabled)
  assert.equal(inventoryReads, reads + 1)
}
page.on('pageerror', error => errors.push(error.message))
page.on('console', msg => { if (msg.type() === 'error') errors.push(msg.text()) })
page.on('response', res => {
  if (res.url().includes('/api/')) statuses.push([res.request().method(), new URL(res.url()).pathname, res.status()])
})

try {
  await page.addInitScript(() => {
    sessionStorage.setItem('moxton.ranch.session', JSON.stringify({ access_token: 'test', refresh_token: 'test' }))
  })
  await page.route('https://maps.googleapis.com/**', route =>
    route.fulfill({ contentType: 'application/javascript', body: 'window.gm_authFailure()' }))
  await page.route(/(?:arcgisonline\.com|arcgis\.com)\/.*\/tile\//, route => route.fulfill({ body: '' }))
  await page.route('**/api/v1/**', route => {
    const request = route.request()
    const key = new URL(request.url()).pathname.split('/').at(-1)
    if (key === 'custom' && request.method() === 'PATCH') {
      Object.assign(templates[0], request.postDataJSON())
      return route.fulfill({ json: templates[0] })
    }
    if (key === 'custom' && request.method() === 'DELETE') {
      templates.pop()
      return route.fulfill({ status: 204 })
    }
    if (request.method() === 'POST') {
      if (key === 'task-templates') {
        templates.push({ ...request.postDataJSON(), id: 'custom' })
        return route.fulfill({ status: 201, json: templates[0] })
      }
      const body = request.postDataJSON()
      if (key === 'tasks') {
        tasks.push({ ...body, id: 't' + tasks.length, photos: [], cost_items: [], status: 'TODO', version: 1 })
        return route.fulfill({ status: 201, json: tasks.at(-1) })
      }
      if (key === 'inventories') {
        posts.push(body)
        inventories.push({ ...body, id: 'stock' + inventories.length, is_active: true })
        return route.fulfill({ status: 201, json: inventories.at(-1) })
      }
      if (key === 'complete') {
        completion = body
        Object.assign(tasks[0], body, { status: 'DONE' })
        return route.fulfill({ json: tasks[0] })
      }
    }
    if (key === 'inventories') inventoryReads++
    return route.fulfill({ json: key in data ? data[key] : [] })
  })

  await page.goto(base + '/ranch/tasks')
  await click('task-create-btn')
  assert.equal(taskTemplates.length, 9)
  for (const template of taskTemplates) {
    await click('task-template-' + template.activity_code)
    assert.equal(await id('task-title-input').inputValue(), ranchZh[template.titleKey])
    assert.equal(await id('task-notes-input').inputValue(), ranchZh[template.notesKey])
    assert.equal(await id('task-weather-sensitive-checkbox').getAttribute('aria-checked'), String(template.weather_sensitive))
    assert.equal((await id('task-activity-code-select').innerText()).trim(), ranchZh[template.titleKey])
  }
  await tag('task-activity-code', 'CUSTOM_CHECK')
  await tag('task-qty-unit', 'head', 'head（头）')
  await clearSelect('task-activity-code-select')
  await clearSelect('task-qty-unit-select')
  assert.doesNotMatch(await id('task-qty-unit-select').innerText(), /head/)
  assert.doesNotMatch(await id('task-activity-code-select').innerText(), /CUSTOM_CHECK/)
  await tag('task-qty-unit', 'crate')
  assert.equal(await id('task-qty-unit-input').getAttribute('maxlength'), '16')
  await click('task-template-SHEARING')
  assert.equal(await id('task-title-input').inputValue(), ranchZh.taskTemplateTitle_SHEARING)
  assert.equal(await id('task-weather-sensitive-checkbox').getAttribute('aria-checked'), 'true')
  await click('task-target-select')
  await click('task-target-option-mob')
  await click('task-template-FEEDING')
  assert.equal(await id('task-title-input').inputValue(), '补饲 / 投料')
  assert.ok(await id('task-dialog-save-btn').isEnabled())
  await clearSelect('task-target-select')
  assert.ok(await id('task-target-select').isVisible())
  assert.ok(await id('task-dialog-save-btn').isDisabled())
  await click('task-target-select')
  await click('task-target-option-mob')
  await click('task-template-ROUTINE_CHECK')
  assert.ok(await id('task-dialog-save-btn').isDisabled())
  await click('task-template-DRENCHING')
  assert.ok(await id('task-dialog-save-btn').isDisabled())
  await click('task-target-select')
  await click('task-target-option-mob')
  await fill('task-title-input', 'North mob drench')
  await click('task-dialog-save-btn')
  await click('task-edit-t0')
  await id('task-title-input').waitFor()
  await click('task-template-save-btn')
  assert.equal(await id('task-template-name-input').inputValue(), 'North mob drench')
  await fill('task-template-name-input', 'Mob care')
  await click('task-template-submit-btn')
  await id('task-template-custom-custom').waitFor()
  assert.deepEqual(templates[0], {
    id: 'custom', name: 'Mob care', title: 'North mob drench', activity_code: 'DRENCHING',
    task_category: 'LIVESTOCK', default_target_type: 'FLOCK', default_qty_unit: 'crate',
    weather_sensitive: false, notes: ranchZh.taskTemplateNotes_DRENCHING,
  })
  await click('task-template-manage-btn')
  await click('task-template-edit-custom')
  await fill('task-template-name-input', 'Edited')
  await fill('task-template-title-input', 'Check flock')
  await tag('task-template-unit', 'head', 'head（头）')
  await click('task-template-submit-btn')
  await id('task-template-row-custom').waitFor()
  await click('task-template-cancel-btn')
  assert.equal((await id('task-template-custom-custom').innerText()).trim(), 'Edited')
  assert.equal(tasks[0].title, 'North mob drench')
  assert.equal(tasks[0].target_id, 'mob')
  assert.equal(tasks[0].qty_unit, 'crate')
  assert.equal(tasks[0].activity_code, 'DRENCHING')
  assert.equal(tasks[0].weather_sensitive, false)
  assert.equal(tasks[0].notes, ranchZh.taskTemplateNotes_DRENCHING)
  await click('panel-dialog-cancel-btn')

  await click('task-create-btn')
  await click('task-template-SPRAY_FERTILISE')
  await click('task-target-select')
  await click('task-target-option-north')
  assert.ok(await id('task-dialog-save-btn').isEnabled())
  await click('task-template-custom-custom')
  assert.equal(await id('task-title-input').inputValue(), 'Check flock')
  assert.equal((await id('task-qty-unit-select').innerText()).trim(), 'head（头）')
  assert.ok(await id('task-dialog-save-btn').isDisabled())
  await click('panel-dialog-cancel-btn')
  await click('task-detail-t0')
  assert.match(await id('task-detail-activity').innerText(), /驱虫/)
  await fill('task-actual-qty-input', '12')
  await click('task-add-cost-btn')
  await fill('task-cost-name-0', 'Transport')
  await fill('task-cost-unit-cost-0', '35')
  await click(quick + 'btn')
  await fill(quick + 'name-input', 'Drench')
  assert.equal((await id(quick + 'unit-select').innerText()).trim(), 'mL')
  assert.equal(await id(quick + 'unit-input').getAttribute('maxlength'), '16')
  await tag(quick + 'unit', 'bottle')
  await choose(quick + 'category-select', 'FEED')
  assert.equal((await id(quick + 'unit-select').innerText()).trim(), 'bottle')
  await choose(quick + 'category-select', 'LIVESTOCK_TREATMENT')
  await tag(quick + 'unit', 'dose', 'dose（剂）')
  await fill(quick + 'qty-input', '-1')
  assert.ok(await id(quick + 'submit-btn').isDisabled())
  await fill(quick + 'qty-input', '0')
  assert.ok(await id(quick + 'submit-btn').isDisabled())
  await fill(quick + 'qty-input', '100')
  await fill(quick + 'cost-input', '-1')
  assert.ok(Number(await id(quick + 'cost-input').inputValue()) >= 0)
  await fill(quick + 'cost-input', '0.75')
  await fill(quick + 'batch-input', 'B1')
  await click(quick + 'expiry-input')
  await page.keyboard.type('2030-05-22')
  await page.keyboard.press('Enter')
  await fill(quick + 'whp-input', '7')
  await fill(quick + 'esi-input', '14')
  await saveStock()
  assert.deepEqual(posts[0], {
    category: 'LIVESTOCK_TREATMENT', name: 'Drench', unit: 'dose', remaining_qty: 100,
    batch_no: 'B1', expiry_date: '2030-05-22', meat_whp_days: 7, esi_days: 14, cost_per_unit: 0.75,
  })
  assert.match(await id('task-inventory-select-0').innerText(), /Drench/)
  await fill('task-inventory-qty-0', '5')
  await fill('task-inventory-notes-0', 'First')
  await click('task-add-inventory-btn')
  await fill('task-inventory-qty-1', '8')
  await fill('task-inventory-notes-1', 'Second')
  await click(quick + 'btn-1')
  await fill(quick + 'name-input', 'Discard')
  await click(quick + 'cancel-btn')
  await click('dirty-guard-confirm-btn')
  await hidden(quick + 'form')
  assert.equal(posts.length, 1)
  await click(quick + 'btn-1')
  assert.equal(await id(quick + 'name-input').inputValue(), '')
  await click(quick + 'category-select')
  await click(quick + 'category-select-option-FEED')
  await fill(quick + 'name-input', 'Hay')
  assert.equal((await id(quick + 'unit-select').innerText()).trim(), 'kg')
  await fill(quick + 'qty-input', '40')
  await saveStock()
  assert.deepEqual(posts[1], {
    category: 'FEED', name: 'Hay', unit: 'kg', remaining_qty: 40,
    batch_no: null, expiry_date: null, meat_whp_days: 0, esi_days: 0,
  })
  assert.match(await id('task-inventory-select-1').innerText(), /Hay/)
  await click('task-complete-btn')
  await hidden('task-inventory-section')
  assert.equal(completion.actual_qty, 12)
  assert.equal(completion.cost_items[0].item_name, 'Transport')
  assert.equal(completion.cost_items[0].total_cost, 35)
  assert.deepEqual(completion.inventory_applications.map(row => [row.inventory_id, row.quantity_used, row.notes]),
    [['stock0', 5, 'First'], ['stock1', 8, 'Second']])

  await page.evaluate(() => localStorage.setItem('moxton.locale', 'en-AU'))
  await page.goto(base + '/ranch/zones?zone_id=north&tab=activity')
  await click('zone-tab-quick-task-btn')
  await click('task-template-custom-custom')
  assert.equal(await id('quick-task-zone-input').inputValue(), zone.name)
  assert.equal(await id('quick-task-title-input').inputValue(), 'Check flock')
  assert.equal((await id('quick-task-qty-unit-select').innerText()).trim(), 'head')
  await click('task-template-manage-btn')
  await click('task-template-delete-custom')
  await click('task-template-submit-btn')
  await hidden('task-template-custom-custom')
  assert.equal(templates.length, 0)
  await click('task-template-FEEDING')
  assert.equal((await id('quick-task-activity-code-select').innerText()).trim(), ranchEn.taskTemplateTitle_FEEDING)
  await click('task-template-DEVICE_CHECK')
  await click('task-template-SHEARING')
  assert.equal(await id('quick-task-zone-input').inputValue(), zone.name)
  assert.equal((await id('quick-task-activity-code-select').innerText()).trim(), ranchEn.taskTemplateTitle_SHEARING)
  await click('quick-task-submit-btn')
  await id('zone-activity-task-t1').waitFor()
  assert.equal(tasks[1].qty_unit, 'head')
  assert.equal(tasks[1].target_type, 'ZONE')
  assert.equal(tasks[1].target_id, zone.id)
  assert.equal(tasks[1].activity_code, 'SHEARING')
  assert.equal(tasks[1].title, ranchEn.taskTemplateTitle_SHEARING)
  assert.equal(tasks[1].notes, ranchEn.taskTemplateNotes_SHEARING)
  assert.equal(tasks[1].weather_sensitive, true)

  await page.goto(base + '/ranch/inventory')
  await click('inventory-create-btn')
  await choose('inventory-category-select', 'FEED')
  assert.equal((await id('inventory-unit-select').innerText()).trim(), 'kg')
  await tag('inventory-unit', 'bag')
  await choose('inventory-category-select', 'PADDOCK_INPUT')
  assert.equal((await id('inventory-unit-select').innerText()).trim(), 'bag')
  await clearSelect('inventory-unit-select')
  await choose('inventory-category-select', 'LIVESTOCK_TREATMENT')
  assert.equal((await id('inventory-unit-select').innerText()).trim(), 'mL')
  await tag('inventory-unit', 'pack')
  assert.equal(await id('inventory-unit-input').getAttribute('maxlength'), '16')

  await page.evaluate(() => localStorage.setItem('moxton.locale', 'zh-CN'))
  await page.goto(base + '/ranch/livestock')
  await click('livestock-view-table-btn')
  await click('livestock-add-flock-btn')
  assert.ok(await id('flock-drawer-submit-btn').isDisabled())
  await tag('flock-breed', 'Merino', '美利奴')
  assert.ok(await id('flock-drawer-submit-btn').isEnabled())
  await tag('flock-class', 'Ewes', '母羊')
  await choose('flock-species-select', 'CATTLE')
  await tag('flock-breed', 'Angus', '安格斯')
  await tag('flock-class', 'Heifers', '育成母牛')
  await tag('flock-breed', 'Speckle Park')
  await tag('flock-class', 'Yearlings')

  await page.goto(base + '/ranch/assets')
  await click('asset-create-btn')
  await tag('asset-subtype', 'Generator', '发电机')
  await choose('asset-group-select', 'VEHICLE')
  await tag('asset-subtype', 'Ute', '皮卡（Ute）')
  await tag('asset-subtype', 'Farm bike')
  assert.equal(await id('asset-meter-reading-input').count(), 0)
  await choose('asset-meter-type-select', 'KM')
  await fill('asset-meter-reading-input', '123')
  await choose('asset-meter-type-select', 'NONE')
  assert.equal(await id('asset-meter-reading-input').count(), 0)
  await choose('asset-meter-type-select', 'HOURS')
  assert.equal(await id('asset-meter-reading-input').inputValue(), '')

  await page.evaluate(() => localStorage.setItem('moxton.locale', 'en-AU'))
  perms.asset.level = 'operate'
  await page.goto(base + '/ranch/tasks?task_id=t1')
  await id('task-inventory-section').waitFor()
  assert.equal(await id(quick + 'btn').count(), 0)
  await click('task-add-inventory-btn')
  await id('task-inventory-select-0').waitFor()
  assert.equal(await id(quick + 'btn-0').count(), 0)
  assert.deepEqual(errors, [])
  console.log('通过：中英文模板派单、自定义模板管理、分区锁定、空库存与多行回选、取消与完工数据、权限，控制台错误 0')

  // 单独注入一次校验失败，检查未授权单价、保留输入与重试。
  perms.asset.level = 'admin'
  perms.finance.sensitive = false
  await page.reload()
  await click(quick + 'btn')
  await fill(quick + 'name-input', 'Lime')
  await click(quick + 'category-select')
  await click(quick + 'category-select-option-PADDOCK_INPUT')
  assert.equal((await id(quick + 'unit-select').innerText()).trim(), 'L')
  await tag(quick + 'unit', 'kg')
  await fill(quick + 'qty-input', '150')
  assert.equal(await id(quick + 'cost-input').count(), 0)
  await page.route('**/api/v1/ranches/farm/inventories', route =>
    route.fulfill({ status: 422, json: { code: 'VALIDATION_FAILED' } }), { times: 1 })
  await click(quick + 'submit-btn')
  const alert = page.locator('[role="alert"]:visible')
  await alert.waitFor()
  assert.equal(await alert.innerText(), ranchEn.taskQuickInventoryError)
  assert.equal(await id(quick + 'name-input').inputValue(), 'Lime')
  assert.equal((await id(quick + 'unit-select').innerText()).trim(), 'kg')
  assert.equal(await id('task-inventory-row-0').count(), 0)
  await saveStock()
  assert.equal(posts[2].category, 'PADDOCK_INPUT')
  assert.equal(posts[2].remaining_qty, 150)
  assert.ok(!('cost_per_unit' in posts[2]))
  assert.match(await id('task-inventory-select-0').innerText(), /Lime/)
  assert.ok(errors.length <= 1 && errors.every(message => /Failed to load resource: .*422/.test(message)))
  console.log('通过：隐藏财务单价、模拟 HTTP 422 后保留表单并重试，预期网络错误', errors.length)
} catch (error) {
  console.error('接口状态', statuses.slice(-24), '页面提示', await page.locator('[role="alert"]:visible, .n-message:visible').allTextContents(), errors)
  throw error
} finally {
  await browser.close()
  await server.close()
}
