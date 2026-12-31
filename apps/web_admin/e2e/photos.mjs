import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { ranchEn } from '../src/ranch/translations.ts'
import { fillInputByTestId } from './controls.mjs'

export async function checkPhotos({ browser, output }) {
  const page = await browser.newPage({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN' })
  page.setDefaultTimeout(12000)
  const responses = []
  const errors = []
  const puts = []
  const downloads = []
  const byId = id => page.getByTestId(id)
  const click = id => byId(id).click()
  const fill = (id, value) => fillInputByTestId(page, id, value)
  const hidden = id => byId(id).waitFor({ state: 'hidden' })
  const choose = (prefix, files) => byId(prefix + '-input').setInputFiles(files)
  const drag = async (target, files, leave = false) => {
    const dataTransfer = await page.evaluateHandle(items => {
      const transfer = new DataTransfer()
      for (const { name, mimeType, bytes } of items) {
        const data = Uint8Array.from(atob(bytes), c => c.charCodeAt(0))
        transfer.items.add(new File([data], name, { type: mimeType }))
      }
      return transfer
    }, files.map(({ name, mimeType, buffer }) => ({ name, mimeType, bytes: buffer.toString('base64') })))
    try {
      const locator = byId(target)
      await locator.dispatchEvent('dragenter', { dataTransfer })
      await locator.dispatchEvent('dragover', { dataTransfer })
      await byId('asset-photo-drop-prompt').waitFor()
      if (leave) await byId('asset-photo-field').screenshot({ path: join(output, 'photo-drag.png') })
      await locator.dispatchEvent(leave ? 'dragleave' : 'drop', { dataTransfer })
      await hidden('asset-photo-drop-prompt')
    } finally {
      await dataTransfer.dispose()
    }
  }
  const submit = async (id, method, suffix) => {
    const [response] = await Promise.all([
      page.waitForResponse(r => r.request().method() === method && new URL(r.url()).pathname.endsWith(suffix)),
      click(id),
    ])
    assert.ok(response.ok(), suffix + ' HTTP ' + response.status())
    return response.json()
  }
  const image = async locator => {
    await locator.scrollIntoViewIfNeeded()
    await locator.evaluate(el => el.decode())
    assert.ok(await locator.evaluate(el => el.naturalWidth > 0 && el.naturalHeight > 0))
  }
  const thumb = prefix => image(byId(prefix + '-view-0').locator('img'))
  page.on('pageerror', error => errors.push(error.message))
  page.on('console', message => { if (message.type() === 'error') errors.push(message.text()) })
  page.on('response', response => {
    const request = response.request()
    const path = new URL(response.url()).pathname
    if (path.startsWith('/api/') || path.includes('/staging/') || !response.ok()) {
      responses.push([request.method(), path, response.status()])
    }
    if (path.includes('/staging/') && request.method() === 'PUT') puts.push(request)
    if (path.endsWith('/download')) downloads.push(request)
  })

  try {
    // 第二张先模拟存储未配置，再模拟直传中断，第三次保存走真实的跨域测试桶。
    await page.addInitScript(() => {
      const send = window.fetch.bind(window)
      let signs = 0
      window.fetch = async (url, options) => {
        if (String(url).endsWith('/photo-uploads')) {
          signs++
          if (signs === 1) await new Promise(resolve => { window.resumePhotoUpload = resolve })
          if (signs === 2) return new Response(JSON.stringify({ code: 'OBJECT_STORAGE_UNAVAILABLE' }), { status: 503 })
        }
        if (options?.method === 'PUT' && signs === 3 && String(url).includes('/staging/')) {
          throw new TypeError('模拟直传中断')
        }
        return send(url, options)
      }
    })
    await page.goto(process.env.MOXTON_WEB_ORIGIN + '/login')
    await fill('login-account-field', 'owner@example.test')
    await fill('login-password-field', 'workspace-fixture-2026')
    await click('login-submit-btn')
    await page.waitForURL('**/ranch/overview')
    await click('nav-assets')
    // 从随站点发布的牧场照片截取两个不同区域，覆盖三种实际图片格式。
    const crops = await page.evaluate(async () => {
      const source = new Image()
      source.src = '/pasture.webp'
      await source.decode()
      const canvas = document.createElement('canvas')
      canvas.width = canvas.height = 320
      const size = Math.min(source.width / 2, source.height)
      return ['image/png', 'image/jpeg'].map((type, i) => {
        canvas.getContext('2d').drawImage(source, i * (source.width - size), source.height - size, size, size, 0, 0, 320, 320)
        return canvas.toDataURL(type).split(',')[1]
      })
    })
    const png = { name: 'asset.png', mimeType: 'image/png', buffer: Buffer.from(crops[0], 'base64') }
    const jpg = { name: 'site.jpg', mimeType: 'image/jpeg', buffer: Buffer.from(crops[1], 'base64') }
    const landscape = { name: 'pasture.webp', mimeType: 'image/webp',
      buffer: await readFile(new URL('../public/pasture.webp', import.meta.url)) }
    await click('asset-create-btn')
    await fill('asset-name-input', 'Field ute')
    const field = byId('asset-photo-field')
    const add = byId('asset-photo-choose')
    await add.scrollIntoViewIfNeeded()
    assert.equal((await add.boundingBox()).width, (await field.boundingBox()).width)
    assert.equal(await add.evaluate(el => getComputedStyle(el).borderStyle), 'dashed')
    await field.screenshot({ path: join(output, 'photo-empty.png') })
    await drag('asset-photo-choose', [png], true)
    assert.equal(await byId('asset-photo-pending-0').count(), 0)
    await drag('asset-photo-choose', [{ ...png, name: 'invalid.txt', mimeType: 'text/plain' }])
    assert.equal(await byId('asset-photo-pending-0').count(), 0)
    await drag('asset-photo-choose', [landscape, jpg])
    await image(byId('asset-photo-pending-1'))
    await drag('asset-photo-pending-0', [png])
    await image(byId('asset-photo-pending-2'))
    const first = await byId('asset-photo-pending-0').boundingBox()
    const last = await add.boundingBox()
    assert.ok(Math.abs(first.width - first.height) < 1 && Math.abs(last.width - last.height) < 1)
    assert.equal(first.width, last.width)
    assert.equal(first.y, last.y)
    await byId('asset-photo-pending-0').hover()
    await field.screenshot({ path: join(output, 'photo-grid.png'), animations: 'disabled' })
    assert.equal(await byId('asset-photo-discard-0').evaluate(el => getComputedStyle(el).opacity), '1')
    await click('asset-photo-pending-0')
    await image(page.locator('.photo-lightbox img'))
    assert.ok(await page.locator('.photo-lightbox img').evaluate(el => el.src.startsWith('blob:')))
    await click('asset-photo-close')
    await hidden('asset-photo-close')
    await byId('asset-photo-pending-2').hover()
    await click('asset-photo-discard-2')
    await hidden('asset-photo-pending-2')
    const asset = await submit('asset-drawer-submit-btn', 'POST', '/fixed-assets')
    const progress = byId('asset-photo-progress')
    await progress.waitFor()
    assert.match(await progress.innerText(), /1.*2/)
    assert.ok(await add.isDisabled() && await byId('asset-photo-discard-0').isDisabled())
    await field.screenshot({ path: join(output, 'photo-progress.png') })
    await page.evaluate(() => window.resumePhotoUpload())
    const alert = page.locator('.m-form-drawer__error')
    await alert.filter({ hasText: /对象存储暂不可用|Object storage is unavailable/ }).waitFor()
    await image(byId('asset-photo-pending-0'))
    await thumb('asset-photo')
    await click('asset-drawer-submit-btn')
    await alert.filter({ hasText: /直传或校验失败|Photo upload or verification failed/ }).waitFor()
    assert.equal(puts.length, 1)
    await click('asset-drawer-submit-btn')
    await hidden('asset-drawer-submit-btn')
    await image(byId('asset-thumb-' + asset.id))
    assert.equal(puts.length, 2)
    assert.equal(responses.filter(([method, path]) => method === 'POST' && path.endsWith('/fixed-assets')).length, 1)
    await click('asset-detail-' + asset.id)
    await thumb('asset-detail-photo')
    await image(byId('asset-detail-photo-view-1').locator('img'))
    await click('asset-detail-edit-btn')
    await thumb('asset-photo')
    await byId('asset-photo-view-0').hover()
    await click('asset-photo-view-0')
    await image(page.locator('.photo-lightbox img'))
    await click('asset-photo-close')
    await hidden('asset-photo-close')
    await byId('asset-photo-view-0').hover()
    await click('asset-photo-remove-0')
    await choose('asset-photo', png)
    await image(byId('asset-photo-pending-0'))
    await page.screenshot({ path: join(output, 'asset-photos.png') })
    const afterDelete = await submit('asset-drawer-submit-btn', 'DELETE', '/photos/' + new URL(puts[0].url()).pathname.split('/').pop())
    assert.equal(afterDelete.photos.length, 1)
    await hidden('asset-drawer-submit-btn')
    await image(byId('asset-thumb-' + asset.id))
    await click('asset-report-' + asset.id)
    await fill('asset-issue-notes-input', 'Flat tyre')
    await choose('issue-photo', jpg)
    const issue = await submit('asset-issue-submit-btn', 'POST', '/report-issue')
    assert.equal(issue.photos.length, 3)
    assert.deepEqual(issue.extra_json.last_issue.photos, issue.photos.slice(-1))
    await hidden('asset-issue-submit-btn')

    await click('nav-finance')
    await click('finance-tab-transactions')
    await click('finance-create-tx-btn')
    await fill('finance-tx-amount-input', '22.50')
    await choose('finance-photo', png)
    const tx = await submit('finance-tx-create-submit-btn', 'POST', '/finance/transactions')
    assert.equal(tx.receipt_photos.length, 1)
    await hidden('finance-tx-create-submit-btn')
    await click('finance-tx-review-' + tx.id)
    await thumb('finance-review-photo')
    assert.equal(await byId('finance-review-photo-choose').count(), 0)
    assert.equal(await byId('finance-review-photo-remove-0').count(), 0)
    await click('finance-review-photo-view-0')
    await image(page.locator('.photo-lightbox img'))
    await click('finance-review-photo-close')
    await click('finance-tx-edit-btn')
    await thumb('finance-photo')
    await click('finance-photo-remove-0')
    await choose('finance-photo', jpg)
    const edit = await submit('finance-tx-create-submit-btn', 'PATCH', '/finance/transactions/' + tx.id)
    assert.equal(edit.receipt_photos.length, 1)
    assert.notEqual(edit.receipt_photos[0], tx.receipt_photos[0])
    await hidden('finance-tx-create-submit-btn')
    await click('finance-tx-review-' + tx.id)
    await thumb('finance-review-photo')
    await page.screenshot({ path: join(output, 'receipt-photos.png') })
    await click('finance-review-close-btn')

    await click('nav-tasks')
    await click('task-create-btn')
    await fill('task-title-input', 'Repair field ute')
    const task = await submit('task-dialog-save-btn', 'POST', '/tasks')
    await hidden('task-dialog-save-btn')
    await click('task-edit-' + task.id)
    await choose('task-edit-photo', jpg)
    await submit('task-dialog-save-btn', 'PATCH', '/tasks/' + task.id)
    await hidden('task-dialog-save-btn')
    await click('task-detail-' + task.id)
    await image(byId('task-detail-photos').locator('img'))
    await choose('task-complete-photo', png)
    const done = await submit('task-complete-btn', 'POST', '/tasks/' + task.id + '/complete')
    assert.equal(done.status, 'DONE')
    assert.equal(done.photos.length, 2)
    for (const key of done.photos) await image(byId('task-photo-' + key.split('/').pop()).locator('img'))
    assert.equal(await byId('task-complete-photo-choose').count(), 0)
    await click('task-photo-' + done.photos[0].split('/').pop())
    await image(byId('task-photo-preview').locator('img'))
    await click('task-photo-close-btn')
    await hidden('task-photo-preview')
    await page.screenshot({ path: join(output, 'task-photos.png') })
    assert.equal(puts.length, 8)
    for (const put of puts) {
      assert.ok(put.headers()['x-amz-checksum-sha256'])
      assert.ok(!put.headers().authorization && !put.headers().cookie)
    }
    assert.ok(downloads.length >= 6)
    for (const get of downloads) assert.ok(get.headers().authorization)
    await checkTouch(browser, output, landscape, errors)
    assert.deepEqual(errors, [])
    console.log('照片验收通过，拖拽、网格、灯箱、触屏、503 与直传中断可重试，8 次跨域 PUT，资产增删与报修、财务凭证替换、任务编辑及完工预览正常，控制台错误为 0')
  } catch (error) {
    console.error('相关接口及 HTTP 状态', responses.slice(-32), '控制台', errors)
    console.error('页面错误', await page.locator('[role="alert"]:visible, .n-message:visible, .alert:visible').allTextContents())
    await page.screenshot({ path: join(output, 'photos-error.png') })
    throw error
  } finally {
    await page.close()
  }
}

async function checkTouch(browser, output, photo, errors) {
  const page = await browser.newPage({ viewport: { width: 390, height: 844 }, hasTouch: true, locale: 'en-AU' })
  const byId = id => page.getByTestId(id)
  const responses = []
  page.setDefaultTimeout(12000)
  page.on('pageerror', error => errors.push(error.message))
  page.on('console', message => { if (message.type() === 'error') errors.push(message.text()) })
  page.on('response', r => responses.push([new URL(r.url()).pathname, r.status()]))
  try {
    await page.addInitScript(() => localStorage.setItem('moxton.locale', 'en-AU'))
    await page.goto(process.env.MOXTON_WEB_ORIGIN + '/login')
    await fillInputByTestId(page, 'login-account-field', 'owner@example.test')
    await fillInputByTestId(page, 'login-password-field', 'workspace-fixture-2026')
    await byId('login-submit-btn').tap()
    await page.waitForURL('**/ranch/overview')
    await page.goto(process.env.MOXTON_WEB_ORIGIN + '/ranch/assets')
    await byId('asset-create-btn').tap()
    const choose = byId('asset-photo-choose')
    assert.ok((await choose.innerText()).includes(ranchEn.photoDrop))
    const [picker] = await Promise.all([page.waitForEvent('filechooser'), choose.tap()])
    await picker.setFiles([photo, photo])
    const field = byId('asset-photo-field')
    await field.scrollIntoViewIfNeeded()
    await byId('asset-photo-pending-0').evaluate(el => el.decode())
    await field.screenshot({ path: join(output, 'photo-touch.png') })
    assert.ok(await field.evaluate(el => el.scrollWidth <= el.clientWidth))
    assert.equal(await byId('asset-photo-discard-0').evaluate(el => getComputedStyle(el).opacity), '1')
    await byId('asset-photo-pending-0').tap()
    await page.locator('.photo-lightbox img').evaluate(el => el.decode())
    await byId('asset-photo-close').tap()
    await byId('asset-photo-discard-0').tap()
    assert.equal(await byId('asset-photo-pending-1').count(), 0)
  } catch (error) {
    console.error('触屏接口及 HTTP 状态', responses.slice(-15), '页面错误',
      await page.locator('[role="alert"]:visible, .n-message:visible, .alert:visible').allTextContents())
    await page.screenshot({ path: join(output, 'photo-touch-error.png') })
    throw error
  } finally {
    await page.close()
  }
}
