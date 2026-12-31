// 先运行 pnpm build。本用例只使用 Web 预览服务和模拟接口。
import assert from 'node:assert/strict'
import { chromium } from 'playwright'
import { preview } from 'vite'

const ranch = { id: 'farm', name: 'Hill Farm', time_zone: 'Pacific/Auckland', longitude: 149.12, latitude: -35.27 }
const data = {
  me: { id: 'u', active_ranch_id: ranch.id, display_name: 'Owner' },
  ranches: [{ ranch, role: 'owner' }],
  flocks: [{ id: 'mob', name: 'Angus', number: 'C1', quantity: 18, status: 'active', species: 'CATTLE', health_status: 'healthy' }],
  sheep: { items: [], next_cursor: null, total: 0 },
  devices: [{ id: 'counter', name: 'Gate', product_type: 'ai_camera', device_sn: 'C1' }],
  'camera-sessions': { items: [{ id: 's', session_id: 1, started_at_ms: 1000, ended_at_ms: 2000, total: 18, videos: [] }], next_cursor: null },
  'map-summary': null,
  dashboard: {
    active_devices: { ai_camera: 1, wool_analyzer: 0, rfid_printer: 0 }, recent_camera_sessions: [],
    zone_count: 0, flock_count: 1, sheep_count: 0, withholding_flock_count: 1,
    wool_trend: [{ date: new Date().toISOString().slice(0, 10), record_count: 2, mean_um: 19 }],
  },
}
const server = await preview({ preview: { host: '127.0.0.1', port: 0 }, logLevel: 'error' })
const base = 'http://127.0.0.1:' + server.httpServer.address().port
const browser = await chromium.launch({ channel: 'chrome' })
const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, colorScheme: 'light' })
const errors = []
const statuses = []
const id = key => page.getByTestId(key)
const click = key => id(key).click()
const text = async key => (await id(key).innerText()).trim()
const css = (key, name) => id(key).evaluate((el, prop) => getComputedStyle(el).getPropertyValue(prop).trim(), name)
const stored = key => page.evaluate(k => localStorage.getItem('moxton.theme.' + k), key)
const screenshot = name => page.screenshot({ path: 'output/playwright/theme-' + name + '.png', animations: 'disabled' })
const setColor = async hex => {
  await click('theme-custom-color-btn')
  const input = id('theme-custom-color-input')
  await input.click()
  if (hex === '#F8ED38') await screenshot('picker')
  await input.fill(hex)
  await input.blur()
  await input.press('Escape')
  await input.waitFor({ state: 'hidden' })
  assert.equal(await stored('customColor'), hex)
  assert.equal(await css('theme-picker-btn', '--brand-accent'), hex)
}
page.setDefaultTimeout(8000)
page.on('pageerror', e => errors.push(e.message))
page.on('console', msg => { if (msg.type() === 'error') errors.push(msg.text()) })
page.on('response', res => {
  if (res.url().includes('/api/')) statuses.push([new URL(res.url()).pathname, res.status()])
})

try {
  await page.addInitScript(() => {
    sessionStorage.setItem('moxton.ranch.session', JSON.stringify({ access_token: 'test', refresh_token: 'test' }))
    document.addEventListener('readystatechange', () => {
      if (document.readyState === 'interactive') window.firstCanvas = getComputedStyle(document.documentElement).backgroundColor
    })
  })
  await page.route('https://maps.googleapis.com/**', route =>
    route.fulfill({ contentType: 'application/javascript', body: 'window.gm_authFailure()' }))
  await page.route(/(?:arcgisonline\.com|arcgis\.com)\/.*\/tile\//, route => route.fulfill({ body: '' }))
  await page.route('**/api/v1/**', route => {
    const key = new URL(route.request().url()).pathname.split('/').at(-1)
    return route.fulfill({ json: key in data ? data[key] : [] })
  })

  await page.goto(base + '/ranch/livestock')
  const add = 'livestock-add-flock-btn'
  assert.equal(await text('nav-livestock'), '畜群管理')
  assert.equal(await text('nav-camera'), 'AI 计数归档')
  assert.equal(await text(add), '新建畜群')
  assert.equal(await text('livestock-tab-sheep'), '耳标个体')
  await id('nav-livestock').hover()
  assert.equal(await css('nav-livestock', 'text-decoration-line'), 'none')
  await click('theme-picker-btn')
  assert.equal(await css(add, '--bg-canvas'), '#09090B')
  assert.equal(await css(add, '--brand-accent'), '#F97316')
  assert.equal(await css(add, '--action-primary'), '#EA580C')
  assert.equal(await css(add, 'border-radius'), '8px')
  await screenshot('default')
  await setColor('#F8ED38')
  assert.equal(await css(add, '--n-text-color'), '#000000')
  await click('theme-neutral-stone')
  await click('theme-radius-sm')
  assert.equal(await css(add, '--bg-canvas'), '#0C0A09')
  assert.equal(await css(add, 'border-radius'), '4px')
  await click('theme-mode-system')
  assert.equal(await css(add, '--bg-canvas'), '#F5F5F4')
  await click('theme-mode-light')
  await click('theme-neutral-slate')
  await click('theme-radius-lg')
  await setColor('#301284')
  assert.equal(await css(add, '--n-text-color'), '#FFFFFF')
  await page.reload()
  await id(add).waitFor()
  assert.equal(await page.evaluate(() => window.firstCanvas), 'rgb(241, 245, 249)')
  assert.equal(await css(add, '--bg-canvas'), '#F1F5F9')
  assert.equal(await css(add, '--n-color'), '#301284')
  assert.equal(await css(add, 'border-radius'), '12px')
  await click('theme-picker-btn')
  assert.equal(await id('theme-neutral-slate').getAttribute('aria-pressed'), 'true')
  await id('theme-neutral-slate').hover()
  await screenshot('custom')
  for (const preset of ['blue', 'emerald', 'amber', 'orange']) {
    await click('theme-accent-' + preset)
    assert.equal(await stored('customColor'), null)
    assert.equal(await stored('accent'), preset)
  }
  await click('theme-picker-btn')
  await click('livestock-tab-sheep')
  await page.getByText('暂无匹配的耳标个体。临时样本可在测毛中心查看。').waitFor()
  assert.match(await page.locator('main').innerText(), /匹配 0 头耳标个体/)
  await click('locale-toggle-btn')
  assert.equal(await text('nav-livestock'), 'Livestock')
  assert.equal(await text('nav-camera'), 'Counting archive')
  assert.equal(await text('livestock-tab-sheep'), 'Tagged livestock')
  assert.match(await page.locator('main').innerText(), /No matching tagged livestock/)
  await click('theme-picker-btn')
  assert.equal(await text('theme-neutral-slate'), 'Slate')
  assert.equal(await text('theme-custom-color-btn'), 'Custom colour')
  await id('theme-neutral-slate').hover()
  await screenshot('en')
  await click('nav-camera')
  await click('camera-confirm-count-1')
  assert.match(await page.getByRole('dialog').innerText(), /The counter recorded 18 head/)
  await click('panel-dialog-close-btn')
  await click('locale-toggle-btn')
  await click('camera-confirm-count-1')
  assert.match(await page.getByRole('dialog').innerText(), /AI 计数仪观测到 18 头/)
  await click('panel-dialog-close-btn')
  await click('nav-overview')
  await page.locator('.workspace-chart svg').waitFor()
  await click('theme-picker-btn')
  await setColor('#A72390')
  await page.locator('.workspace-chart svg [fill="#A72390" i]').first().waitFor()
  await click('nav-zones')
  const before = await css('map-topbar', 'background-color')
  await click('theme-picker-btn')
  await click('theme-mode-dark')
  assert.equal(await css('map-topbar', 'border-radius'), '18px')
  assert.notEqual(await css('map-topbar', 'background-color'), before)
  assert.equal(await css('map-topbar', '--boundary'), '#A72390')
  await click('theme-accent-blue')
  await setColor('#1F9071')
  await click('theme-reset-btn')
  assert.ok(await id('theme-reset-btn').isDisabled())
  await page.reload()
  await id('map-topbar').waitFor()
  assert.equal(await page.evaluate(() => window.firstCanvas), 'rgb(9, 9, 11)')
  assert.deepEqual(await Promise.all(['mode', 'accent', 'neutral', 'radius', 'customColor'].map(stored)),
    ['dark', 'orange', 'zinc', 'md', null])
  assert.equal(await css('map-topbar', 'border-radius'), '14px')
  assert.equal(await css('map-topbar', '--boundary'), '#F97316')
  assert.deepEqual(errors, [])
  console.log('通过中英文畜群管理与 AI 计数归档、取色、灰阶、圆角、刷新、图表与地图联动、恢复默认，控制台错误 0')
} catch (error) {
  console.error('接口状态', statuses.slice(-20), '页面提示', await page.locator('[role="alert"]:visible, .n-message:visible').allTextContents(), errors)
  await screenshot('failure')
  throw error
} finally {
  await browser.close()
  await server.close()
}
