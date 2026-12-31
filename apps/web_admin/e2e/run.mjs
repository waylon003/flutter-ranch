import { execFileSync, spawn } from 'node:child_process'
import { mkdtemp, mkdir, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { createServer, preview } from 'vite'
import { chromium } from 'playwright'
import { checkWorkspace } from './workspace.mjs'
import { checkM1Assets } from './m1-assets.mjs'
import { checkM2Tasks } from './m2-tasks.mjs'
import { checkM3Finance } from './m3-finance.mjs'
import { checkM6CalendarReports } from './m6-calendar-reports.mjs'
import { checkM7InventoryWhp } from './m7-inventory-whp.mjs'

import { checkMapTransfers } from './map-transfers.mjs'
import { checkPhotos } from './photos.mjs'

const mapMoves = process.env.MOXTON_E2E_MAP_TRANSFERS === '1'
const photos = process.argv.includes('--photos')
const dist = photos && process.argv.includes('--dist')
const m1Only = process.env.MOXTON_E2E_M1_ONLY === '1'
const m2Only = process.env.MOXTON_E2E_M2_ONLY === '1'
const m3Only = process.env.MOXTON_E2E_M3_ONLY === '1'
const m6Only = process.env.MOXTON_E2E_M6_ONLY === '1'
const m7Only = process.env.MOXTON_E2E_M7_ONLY === '1'
const output = resolve('output/playwright')
await mkdir(output, {recursive: true})
const dir = await mkdtemp(join(tmpdir(), 'moxton-web-'))
let backend, finished, browser, vite
async function waitForFile(filename) {
  for (let attempt = 0; attempt < 600; attempt++) {
    if (backend.exitCode !== null) throw new Error('Go 测试服务提前退出')
    try { return await readFile(join(dir, filename), 'utf8') }
    catch (error) { if (error.code !== 'ENOENT') throw error }
    await delay(150)
  }
  throw new Error('等待测试数据超时 ' + filename)
}
try {
  if (!process.env.TEST_DATABASE_URL) throw new Error('请设置独立测试库 TEST_DATABASE_URL')
  if (!mapMoves && !photos && !m1Only && !m2Only && !m3Only && !m6Only && !m7Only) {
    const encoders = execFileSync('ffmpeg', ['-hide_banner', '-encoders'], {encoding:'utf8',windowsHide:true})
    const encoder = encoders.includes('libx264 ') ? 'libx264' : 'h264_mf'
    execFileSync('ffmpeg', ['-loglevel','error','-f','lavfi','-i','testsrc2=size=480x270:rate=15',
      '-t','3','-an','-c:v',encoder,'-pix_fmt','yuv420p','-movflags','+faststart',join(dir,'fixture.mp4')], {windowsHide:true})
  }
  backend = spawn('go', ['test','-tags','web_e2e','-count=1','-timeout=45m','-v','-run','^TestWebWorkspace$','./internal/server'], {
    cwd:resolve('../../backend'), stdio:'inherit',windowsHide:true,env:{...process.env,MOXTON_WEB_FIXTURE_DIR:dir,MOXTON_WEB_SUITE:(mapMoves||photos||m1Only||m2Only||m3Only||m6Only||m7Only)?'m1':'ranch'},
  })
  finished = new Promise(resolve => {
    backend.once('error', () => resolve(1))
    backend.once('exit', code => resolve(code ?? 1))
  })
  process.env.MOXTON_API_ORIGIN = await waitForFile('server.url')
  if (mapMoves || process.env.MOXTON_E2E_GRID === '1') process.env.VITE_GOOGLE_MAPS_API_KEY = ''
  const server = {host:'localhost',port:0,strictPort:false,proxy:{'/api':process.env.MOXTON_API_ORIGIN}}
  if (dist) vite = await preview({preview:server,logLevel:'error'})
  else {
    vite = await createServer({ server,logLevel:'error' })
    await vite.listen()
  }
  process.env.MOXTON_WEB_ORIGIN = `http://localhost:${vite.httpServer.address().port}`
  await writeFile(join(dir, 'web.origin'), process.env.MOXTON_WEB_ORIGIN)
  browser = await chromium.launch({channel:'chrome', args:mapMoves ? ['--enable-unsafe-swiftshader'] : []})
  const errors = []
  const statuses = []
  const expectedNetworkErrors = [
    [/\/auth\/social\/sessions$/, /status of (400|409) /],
    [/\/auth\/sessions$/, /status of 401 /],
    [/\/(devices|zones)\/[0-9a-f-]+$/, /status of 409 /],
    [/\/(movements|apply)$/, /status of 409 /],
    [/\/sheep$/, /status of 409 |net::ERR_FAILED/],
  ]
  const monitored = {
    contexts: () => browser.contexts(),
    async newPage(options) {
      const page = await browser.newPage(options)
      page.on('pageerror', error => errors.push(error.stack ?? error.message))
      page.on('console', event => {
        if (event.type() !== 'error') return
        const message = event.text()
        // 冲突、权限与断网等用例会有 Chrome 网络诊断，单列并由各用例校验响应。
        const path = new URL(event.location().url || page.url()).pathname
        if (message.startsWith('Failed to load resource:') &&
          expectedNetworkErrors.some(([endpoint, code]) => endpoint.test(path) && code.test(message))) {
          console.log('预期异常用例的网络响应', path, message)
        } else errors.push(path + ' ' + message)
      })
      page.on('response', res => {
        const path = new URL(res.url()).pathname
        if (path.startsWith('/api/')) statuses.push([res.request().method(), path, res.status()])
      })
      return page
    },
  }
  const suite = mapMoves ? checkMapTransfers : photos ? checkPhotos : m2Only ? checkM2Tasks : m3Only ? checkM3Finance
    : m6Only ? checkM6CalendarReports : m7Only ? checkM7InventoryWhp : m1Only ? checkM1Assets : checkWorkspace
  try {
    await suite({ browser: monitored, output, dir, waitForFile })
    if (errors.length) throw new Error(errors.join('\n'))
    console.log('应用控制台错误和未捕获异常 0')
  } catch (error) {
    console.error('接口状态', statuses.slice(-15))
    for (const context of browser.contexts()) {
      for (const page of context.pages()) {
        console.error('页面提示', await page.locator('[role="alert"]:visible, .n-message:visible').allTextContents())
      }
    }
    throw error
  }
  await writeFile(join(dir, 'browser-passed'), '')
} catch (error) {
  console.error(String(error.stack ?? error).replace(/https?:\/\/[^\s]+/g, '[URL]').slice(0,1200))
  process.exitCode = 1
} finally {
  await browser?.close()
  await vite?.close()
  await writeFile(join(dir, 'done'), '')
  if (await finished) process.exitCode = 1
  await rm(dir, { recursive:true, force:true })
}
