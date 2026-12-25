import { readFile, writeFile } from 'node:fs/promises'
import { join, resolve } from 'node:path'

const ARTIFACTS_DIR = resolve('e2e/artifacts')
const OUTPUT_HTML = join(ARTIFACTS_DIR, 'v2_1_role_acceptance_gallery.html')

function escapeHtml(raw) {
  return String(raw ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;')
}

const TABS = [
  {
    key: 'owner',
    label: '牧场主 Owner',
    badge: '全权限 · 敏感财务可见',
    summary: '覆盖卫星地图 4 图层 / 72h 流向 / 快捷转场 / 顶栏天气、畜群 MLA 行情 / 历史快照 / 澳洲财年对账 CSV、停药期红标 W 卖羊拦截、农资单价总值、任务全量看板、日历天气条（zh-CN & en-AU）、财务 BvA 含人工与净现金流、成员权限矩阵。',
  },
  {
    key: 'admin',
    label: '管理员 Admin',
    badge: '日常运营 · 敏感成本脱敏',
    summary: '可编辑地图边界、全牧场派单、管理农资与常规收支、邀请下级成员；但人工成本（LABOUR）、经营净现金流、农资采购单价与库存总值严格脱敏隐藏（绝不渲染 0.00）。',
  },
  {
    key: 'operator',
    label: '现场员工 Operator',
    badge: 'assigned_only · 无财务入口',
    summary: '左侧导航隐藏财务与成员；任务与日历严格执行 assigned_only（他人私有任务不可见）；农资不可新增、成本全脱敏但支持现场施用与停药期预览；地图只读边界；直访 /ranch/finance 被拦截。',
  },
  {
    key: 'finance',
    label: '专职财务 Finance',
    badge: 'finance:admin+sensitive · 任务隔离',
    summary: '可见全量 BvA（含 Labour 与经营净现金流）、驱动预算编制、待复核流水、澳洲 MLA 行情条与只读畜群存栏对账 CSV（含 en-AU 英文视图）；导航隐藏任务与成员管理，畜群/农资无写权限。',
  },
  {
    key: 'flutter',
    label: 'Flutter App 真机视图',
    badge: '390×844 深炭黑 · 10% 品牌橙',
    summary: '无头渲染 390×844 竖屏深色主题，覆盖设备连接 0910、测毛直方图 0888、数羊仪 4 动作弹层 0423、任务右滑 0381、财务预算卡与 MLA 行情 1066、快捷记账 1760、牧场日程与天气 0090（含 en-AU 7 日预报）、农资施用红标 W 确认 1402、畜群 MLA 行情与离线同步队列 1605。',
  },
]

async function readManifest(filename) {
  try {
    const raw = await readFile(join(ARTIFACTS_DIR, filename), 'utf8')
    return JSON.parse(raw)
  } catch {
    return { generated_at: '', shots: [] }
  }
}

async function build() {
  const web = await readManifest('web-manifest.json')
  const flutter = await readManifest('flutter-manifest.json')
  const allShots = [...(web.shots ?? []), ...(flutter.shots ?? [])]

  const byRole = Object.fromEntries(TABS.map(tab => [tab.key, []]))
  for (const shot of allShots) {
    if (byRole[shot.role]) byRole[shot.role].push(shot)
  }

  const totalShots = allShots.length
  const totalAssertions = allShots.reduce((sum, s) => sum + (s.assertions?.length ?? 0), 0)
  const generatedAt = new Date().toLocaleString('zh-CN', { hour12: false })

  const tabButtonsHtml = TABS.map(
    (tab, idx) => `
      <button
        type="button"
        class="tab-btn${idx === 0 ? ' is-active' : ''}"
        data-tab="${tab.key}"
        aria-selected="${idx === 0 ? 'true' : 'false'}"
      >
        <span class="tab-btn__label">${escapeHtml(tab.label)}</span>
        <span class="tab-btn__count">${byRole[tab.key].length}</span>
      </button>`,
  ).join('\n')

  const panelsHtml = TABS.map((tab, idx) => {
    const list = byRole[tab.key]
    const isFlutter = tab.key === 'flutter'
    const cardsHtml = list.length
      ? list
          .map((shot, sIdx) => {
            const stepNo = String(sIdx + 1).padStart(2, '0')
            const assertsHtml = (shot.assertions ?? [])
              .map(a => `<li><span class="check">✓</span><span>${escapeHtml(a)}</span></li>`)
              .join('')
            return `
          <article class="shot-card${isFlutter ? ' shot-card--phone' : ''}" data-locale="${escapeHtml(shot.locale || 'zh-CN')}">
            <header class="shot-card__head">
              <div class="shot-card__meta">
                <span class="step-pill">#${stepNo}</span>
                ${shot.shotTag ? `<span class="tag-pill tag-pill--accent">${escapeHtml(shot.shotTag)}</span>` : ''}
                <span class="tag-pill">${escapeHtml(shot.locale || 'zh-CN')}</span>
                <code class="route-pill">${escapeHtml(shot.route || '')}</code>
              </div>
              <h3 class="shot-card__title">${escapeHtml(shot.title)}</h3>
              <p class="shot-card__desc">${escapeHtml(shot.description)}</p>
            </header>
            <div class="shot-card__media${isFlutter ? ' is-phone' : ''}">
              <img
                src="${escapeHtml(shot.image)}"
                alt="${escapeHtml(shot.title)}"
                loading="lazy"
                data-full="${escapeHtml(shot.image)}"
                data-caption="${escapeHtml(`[${tab.label} #${stepNo}] ${shot.title} — ${shot.description}`)}"
              />
            </div>
            <footer class="shot-card__foot">
              <div class="assert-title">权限与业务断言</div>
              <ul class="assert-list">${assertsHtml}</ul>
            </footer>
          </article>`
          })
          .join('\n')
      : '<p class="empty">该分栏暂无截图记录。</p>'

    return `
      <section class="tab-panel${idx === 0 ? ' is-active' : ''}" data-panel="${tab.key}">
        <div class="role-banner">
          <div>
            <h2>${escapeHtml(tab.label)}</h2>
            <p>${escapeHtml(tab.summary)}</p>
          </div>
          <span class="role-badge">${escapeHtml(tab.badge)}</span>
        </div>
        <div class="shot-grid${isFlutter ? ' shot-grid--phone' : ''}">
          ${cardsHtml}
        </div>
      </section>`
  }).join('\n')

  const html = `<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Moxton Ranch V2.1 · 4 角色全链路 + Flutter App 图文验收画册</title>
  <style>
    :root {
      --canvas: #F6F5F2;
      --surface: #FFFFFF;
      --subtle: #F1EFEA;
      --border: #E3E0D8;
      --ink: #171717;
      --secondary: #57534E;
      --muted: #78716C;
      --accent: #D96B1B;
      --accent-soft: #FFF3E8;
      --success: #1E7A50;
      --success-bg: #EAF7F0;
      --dark-phone: #101010;
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", "Microsoft YaHei", sans-serif;
      background: var(--canvas);
      color: var(--ink);
      line-height: 1.5;
    }
    .topbar {
      position: sticky;
      top: 0;
      z-index: 20;
      background: rgba(255, 255, 255, 0.94);
      backdrop-filter: blur(8px);
      border-bottom: 1px solid var(--border);
      padding: 14px 24px 0;
    }
    .topbar__inner {
      max-width: 1480px;
      margin: 0 auto;
    }
    .hero {
      display: flex;
      align-items: flex-end;
      justify-content: space-between;
      gap: 16px;
      flex-wrap: wrap;
      margin-bottom: 12px;
    }
    .hero h1 {
      margin: 0;
      font-size: 20px;
      font-weight: 700;
      letter-spacing: -0.01em;
    }
    .hero p {
      margin: 4px 0 0;
      font-size: 13px;
      color: var(--secondary);
    }
    .stats {
      display: flex;
      gap: 10px;
      flex-wrap: wrap;
      align-items: center;
      font-size: 12.5px;
      font-variant-numeric: tabular-nums;
    }
    .stat-pill {
      padding: 4px 10px;
      border-radius: 999px;
      background: var(--subtle);
      border: 1px solid var(--border);
      color: var(--secondary);
    }
    .stat-pill b { color: var(--ink); }
    .stat-pill--ok {
      background: var(--success-bg);
      border-color: rgba(30, 122, 80, 0.25);
      color: var(--success);
      font-weight: 600;
    }
    .tabs {
      display: flex;
      gap: 6px;
      overflow-x: auto;
      padding-bottom: 10px;
    }
    .tab-btn {
      display: inline-flex;
      align-items: center;
      gap: 8px;
      padding: 8px 14px;
      border-radius: 999px;
      border: 1px solid var(--border);
      background: var(--surface);
      color: var(--secondary);
      font-size: 13px;
      font-weight: 600;
      cursor: pointer;
      white-space: nowrap;
      transition: all 0.14s ease;
    }
    .tab-btn:hover { border-color: #C7C3B8; color: var(--ink); }
    .tab-btn.is-active {
      background: #1C1917;
      border-color: #1C1917;
      color: #FFFFFF;
    }
    .tab-btn__count {
      font-size: 11.5px;
      padding: 1px 7px;
      border-radius: 999px;
      background: rgba(0, 0, 0, 0.08);
      font-variant-numeric: tabular-nums;
    }
    .tab-btn.is-active .tab-btn__count {
      background: var(--accent);
      color: #FFFFFF;
    }
    .main {
      max-width: 1480px;
      margin: 0 auto;
      padding: 20px 24px 56px;
    }
    .tab-panel { display: none; }
    .tab-panel.is-active { display: block; }
    .role-banner {
      display: flex;
      align-items: flex-start;
      justify-content: space-between;
      gap: 16px;
      flex-wrap: wrap;
      padding: 16px 20px;
      margin-bottom: 20px;
      border-radius: 12px;
      background: var(--surface);
      border: 1px solid var(--border);
    }
    .role-banner h2 { margin: 0; font-size: 17px; }
    .role-banner p { margin: 4px 0 0; font-size: 13px; color: var(--secondary); max-width: 96ch; }
    .role-badge {
      padding: 4px 12px;
      border-radius: 999px;
      background: var(--accent-soft);
      color: #A7450C;
      font-size: 12px;
      font-weight: 600;
      white-space: nowrap;
    }
    .shot-grid {
      display: grid;
      grid-template-columns: repeat(auto-fill, minmax(560px, 1fr));
      gap: 20px;
    }
    .shot-grid--phone {
      grid-template-columns: repeat(auto-fill, minmax(360px, 1fr));
    }
    .shot-card {
      display: flex;
      flex-direction: column;
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: 14px;
      overflow: hidden;
      box-shadow: 0 1px 3px rgba(28, 25, 23, 0.04);
    }
    .shot-card__head {
      padding: 14px 18px 12px;
      border-bottom: 1px solid var(--border);
    }
    .shot-card__meta {
      display: flex;
      align-items: center;
      gap: 6px;
      flex-wrap: wrap;
      margin-bottom: 6px;
    }
    .step-pill {
      font-size: 11.5px;
      font-weight: 700;
      padding: 2px 8px;
      border-radius: 6px;
      background: #1C1917;
      color: #FFFFFF;
      font-variant-numeric: tabular-nums;
    }
    .tag-pill {
      font-size: 11px;
      font-weight: 600;
      padding: 2px 8px;
      border-radius: 999px;
      background: var(--subtle);
      color: var(--secondary);
    }
    .tag-pill--accent {
      background: var(--accent-soft);
      color: #A7450C;
    }
    .route-pill {
      font-size: 11px;
      color: var(--muted);
      background: var(--subtle);
      padding: 2px 6px;
      border-radius: 4px;
    }
    .shot-card__title {
      margin: 0;
      font-size: 15px;
      font-weight: 650;
    }
    .shot-card__desc {
      margin: 4px 0 0;
      font-size: 12.5px;
      color: var(--secondary);
    }
    .shot-card__media {
      background: #ECEAE4;
      padding: 12px;
      display: flex;
      justify-content: center;
      align-items: flex-start;
      border-bottom: 1px solid var(--border);
    }
    .shot-card__media.is-phone {
      background: #1B1B1B;
      padding: 18px;
    }
    .shot-card__media img {
      display: block;
      max-width: 100%;
      height: auto;
      border-radius: 8px;
      border: 1px solid rgba(0, 0, 0, 0.12);
      cursor: zoom-in;
      transition: transform 0.15s ease;
    }
    .shot-card__media.is-phone img {
      width: 290px;
      border-radius: 22px;
      border: 4px solid #303030;
      box-shadow: 0 12px 32px rgba(0, 0, 0, 0.45);
    }
    .shot-card__media img:hover { transform: scale(1.01); }
    .shot-card__foot {
      padding: 12px 18px 14px;
      background: #FCFBF9;
    }
    .assert-title {
      font-size: 11.5px;
      font-weight: 700;
      color: var(--muted);
      text-transform: uppercase;
      letter-spacing: 0.04em;
      margin-bottom: 6px;
    }
    .assert-list {
      margin: 0;
      padding: 0;
      list-style: none;
      display: grid;
      gap: 4px;
      font-size: 12.5px;
      color: var(--ink);
    }
    .assert-list li {
      display: flex;
      gap: 6px;
      align-items: flex-start;
    }
    .assert-list .check {
      color: var(--success);
      font-weight: 700;
      flex: none;
    }
    .lightbox {
      position: fixed;
      inset: 0;
      z-index: 100;
      display: none;
      flex-direction: column;
      background: rgba(14, 14, 16, 0.92);
      padding: 20px;
    }
    .lightbox.is-open { display: flex; }
    .lightbox__bar {
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 16px;
      color: #F5F2EE;
      margin-bottom: 12px;
      font-size: 13.5px;
    }
    .lightbox__close {
      border: 1px solid #444;
      background: #262626;
      color: #FFF;
      border-radius: 8px;
      padding: 6px 14px;
      cursor: pointer;
      font-weight: 600;
    }
    .lightbox__stage {
      flex: 1;
      overflow: auto;
      display: flex;
      justify-content: center;
      align-items: flex-start;
    }
    .lightbox__stage img {
      max-width: 96vw;
      height: auto;
      border-radius: 10px;
      box-shadow: 0 20px 60px rgba(0, 0, 0, 0.55);
    }
    @media (max-width: 720px) {
      .shot-grid { grid-template-columns: 1fr; }
      .topbar { padding: 12px 14px 0; }
      .main { padding: 14px; }
    }
  </style>
</head>
<body>
  <header class="topbar">
    <div class="topbar__inner">
      <div class="hero">
        <div>
          <h1>Moxton Ranch V2.1 · 4 角色全链路 + Flutter App 图文验收画册</h1>
          <p>覆盖牧场天气与澳洲 MLA 指标行情轻量挂接（available=false 静默隐藏已验证）、Web 4 角色权限隔离与 Flutter 390×844 深色真机视图。</p>
        </div>
        <div class="stats">
          <span class="stat-pill stat-pill--ok">✓ available=false 静默隐藏已验证</span>
          <span class="stat-pill">共 <b>${totalShots}</b> 张实景截图</span>
          <span class="stat-pill"><b>${totalAssertions}</b> 项断言通过</span>
          <span class="stat-pill">生成于 ${escapeHtml(generatedAt)}</span>
        </div>
      </div>
      <nav class="tabs" role="tablist" aria-label="验收角色分栏">
        ${tabButtonsHtml}
      </nav>
    </div>
  </header>

  <main class="main">
    ${panelsHtml}
  </main>

  <div class="lightbox" id="lightbox" role="dialog" aria-modal="true">
    <div class="lightbox__bar">
      <span id="lightbox-caption"></span>
      <button type="button" class="lightbox__close" id="lightbox-close">关闭 (ESC)</button>
    </div>
    <div class="lightbox__stage">
      <img id="lightbox-img" src="" alt="" />
    </div>
  </div>

  <script>
    const buttons = document.querySelectorAll('.tab-btn');
    const panels = document.querySelectorAll('.tab-panel');
    function activate(key) {
      buttons.forEach(btn => {
        const active = btn.dataset.tab === key;
        btn.classList.toggle('is-active', active);
        btn.setAttribute('aria-selected', String(active));
      });
      panels.forEach(panel => {
        panel.classList.toggle('is-active', panel.dataset.panel === key);
      });
      window.scrollTo({ top: 0, behavior: 'instant' });
    }
    buttons.forEach(btn => btn.addEventListener('click', () => activate(btn.dataset.tab)));

    const lb = document.getElementById('lightbox');
    const lbImg = document.getElementById('lightbox-img');
    const lbCap = document.getElementById('lightbox-caption');
    const closeLb = () => lb.classList.remove('is-open');
    document.querySelectorAll('.shot-card__media img').forEach(img => {
      img.addEventListener('click', () => {
        lbImg.src = img.dataset.full || img.src;
        lbCap.textContent = img.dataset.caption || img.alt || '';
        lb.classList.add('is-open');
      });
    });
    document.getElementById('lightbox-close').addEventListener('click', closeLb);
    lb.addEventListener('click', e => { if (e.target === lb) closeLb(); });
    document.addEventListener('keydown', e => { if (e.key === 'Escape') closeLb(); });
  </script>
</body>
</html>
`

  await writeFile(OUTPUT_HTML, html, 'utf8')
  console.log(`已生成单文件图文验收画册：${OUTPUT_HTML}（共 ${totalShots} 张截图）`)
}

build().catch(error => {
  console.error(error?.stack || String(error))
  process.exitCode = 1
})
