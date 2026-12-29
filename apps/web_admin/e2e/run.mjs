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

import { checkPhotos } from './photos.mjs'
import { checkOperations } from './operations.mjs'

const admin = process.argv.includes('--admin')
const photos = process.argv.includes('--photos')
const dist = (admin || photos) && process.argv.includes('--dist')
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
  if (!photos && !m1Only && !m2Only && !m3Only && !m6Only && !m7Only) {
    const encoders = execFileSync('ffmpeg', ['-hide_banner', '-encoders'], {encoding:'utf8',windowsHide:true})
    const encoder = encoders.includes('libx264 ') ? 'libx264' : 'h264_mf'
    execFileSync('ffmpeg', ['-loglevel','error','-f','lavfi','-i','testsrc2=size=480x270:rate=15',
      '-t','3','-an','-c:v',encoder,'-pix_fmt','yuv420p','-movflags','+faststart',join(dir,'fixture.mp4')], {windowsHide:true})
  }
  backend = spawn('go', ['test','-tags','web_e2e','-count=1','-timeout=45m','-v','-run','^TestWebWorkspace$','./internal/server'], {
    cwd:resolve('../../backend'), stdio:'inherit',windowsHide:true,env:{...process.env,MOXTON_WEB_FIXTURE_DIR:dir,MOXTON_WEB_SUITE:admin?'admin':(photos||m1Only||m2Only||m3Only||m6Only||m7Only)?'m1':'ranch'},
  })
  finished = new Promise(resolve => {
    backend.once('error', () => resolve(1))
    backend.once('exit', code => resolve(code ?? 1))
  })
  process.env.MOXTON_API_ORIGIN = await waitForFile('server.url')
  if (process.env.MOXTON_E2E_GRID === '1') process.env.VITE_GOOGLE_MAPS_API_KEY = ''
  const server = {host:'localhost',port:0,strictPort:false,proxy:{'/api':process.env.MOXTON_API_ORIGIN}}
  if (dist) vite = await preview({preview:server,logLevel:'error'})
  else {
    vite = await createServer({ server,logLevel:'error' })
    await vite.listen()
  }
  process.env.MOXTON_WEB_ORIGIN = `http://localhost:${vite.httpServer.address().port}`
  await writeFile(join(dir, 'web.origin'), process.env.MOXTON_WEB_ORIGIN)
  browser = await chromium.launch({channel:'chrome'})
  if (admin) await checkOperations({browser,output,dir,dist,waitForFile})
  else if (photos) await checkPhotos({ browser, output })
  else if (m2Only) await checkM2Tasks({browser,output})
  else if (m3Only) await checkM3Finance({browser,output})
  else if (m6Only) await checkM6CalendarReports({browser,output})
  else if (m7Only) await checkM7InventoryWhp({browser,output})
  else if(m1Only) await checkM1Assets({browser,output})
  else await checkWorkspace({browser,output,dir,waitForFile})
  await writeFile(join(dir, 'browser-passed'), '')
} catch (error) {
  console.error(String(error.stack ?? error).replace(/https?:\/\/[^\s]+/g, '[URL]').slice(0,1200))
  process.exitCode = 1
} finally {
  await Promise.allSettled([browser?.close(), vite?.close()])
  await writeFile(join(dir, 'done'), '')
  if (await finished) process.exitCode = 1
  await rm(dir, { recursive:true, force:true })
}
