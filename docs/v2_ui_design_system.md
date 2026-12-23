# Moxton Ranch V2.0 · 双端视觉 Token 与 UI 统一规范（打磨阶段蓝图）

> **定位与执行时机**：本文档为 **M4 功能收尾后（与硬件量产联调空窗期）** 统一打磨 Web 后台与 Flutter App 页面样式与交互的基线规范。
> **当前阶段纪律（M3 开发期）**：M3 财务功能开发期间**不做全站换皮**，仅守住“不新增散装 CSS、保留 `data-testid`”的止血线；等 M4 全部功能稳定后再按本文档第 5 节分批重构。

---

## 1. 现状诊断（基于仓库真实代码）

| 端侧 | 已有良好基础（必须保留） | 当前核心问题（打磨阶段重点解决） |
| :--- | :--- | :--- |
| **Web 管理端** (`apps/web_admin`) | 已有暖纸面配色 Token（`src/styles/tokens.css`）、`naive-ui` + `unocss` 依赖、基础 `theme.ts`、全局 `tabular-nums` 等宽数字、8 色分区调色板 | `ranch/` 下业务页混用原生 `<table>`/`<input>` + 手写 `style.css`（`.btn`/`.field`/`.badge`）+ 薄包装组件（`PanelDialog`/`Choice`/`PageActions`）；`theme.ts` 仅覆写了 `Input`/`Select`，表格/弹窗/按钮/标签未统一收口 |
| **Flutter App** (`packages/ranch_ui`) | 已有成熟的深色户外主题 `moxton_theme.dart`（`MoxtonColors` / `MoxtonSpacing`）、跨端一致的 8 色 `zonePalette`、浅色打印报告样式 `MoxtonReportStyle` | V2 新增的资产报修、畜群异动、任务打卡页面以“先跑通离线闭环”为目标，卡片层级、单手操作热区、底部弹层、离线队列状态反馈需结合 **OpenUI 移动端交互案例** 统一精修 |

---

## 2. 双端统一视觉 Token 基线（沿用 Moxton 品牌基因）

不推翻 V1 已有品牌气质，保持 **Web 浅色暖纸面（适合长时间办公看报表与预算）+ App 深色高对比（适合澳洲牧场户外强光与大拇指操作）**，共享同一套品牌琥珀橙与语义状态体系：

### 2.1 核心色彩映射表

| 语义角色 | Web 浅色 Token（`tokens.css`） | Flutter 深色 Token（`moxton_theme.dart`） | 使用场景 |
| :--- | :--- | :--- | :--- |
| **页面底色** | `--bg-canvas: #F6F5F2` | `MoxtonColors.canvas: #101010` | 全局画布 |
| **卡片/面板底** | `--bg-surface: #FFFFFF` | `MoxtonColors.surface: #1B1B1B` | 列表卡片、表单区、抽屉 |
| **品牌强调色** | `--brand-accent: #D96B1B`（柔底 `#FFF3E8`） | `MoxtonColors.accent: #E98235` / `#F39A50` | 焦点边框、当前选中、核心高亮数据 |
| **主操作按钮** | `--action-primary: #1C1917`（悬停 `#292524`） | `MoxtonColors.accent` + `accentOn: #1B1008` | 页面唯一主 CTA（新建/保存/确认入账） |
| **成功 / 正常** | `--success: #1E7A50`（底 `#EAF7F0`） | `MoxtonColors.success: #83C9A5` | 正常、已完工、已确认、节支有利 |
| **警告 / 待办** | `--warning: #B45309`（底 `#FEF3C7`） | `MoxtonColors.warning: #F2C26B` | 待审核、维保中、天气降雨预警 |
| **危险 / 异常** | `--danger: #C2352B`（底 `#FDECEC`） | `MoxtonColors.error: #FF8278` | 故障、超支、删除确认、同步永久冲突 |
| **信息 / 进行中** | `--info: #1D5F8A`（底 `#EBF4FA`） | `MoxtonColors.info: #91BDE0` | 进行中、离线待传、观测参考 |

### 2.2 V2 全业务状态标签统一字典（双端一致）

| 业务状态值 | 统一语义色 | 展示约定 |
| :--- | :--- | :--- |
| `ACTIVE` / `CONFIRMED` / `DONE` / `joined` | **Success（绿）** | 实底浅色胶囊（Web）/ 描边微底胶囊（App） |
| `MAINTENANCE` / `PENDING_REVIEW` / `invited` | **Warning（琥珀黄）** | 突出待处理动作，支持筛选直达 |
| `BROKEN` / `VOID` / `expired` / `quarantine` | **Danger（红）** | 告警高亮 |
| `IN_PROGRESS` / `DRAFT` / `OFFLINE_QUEUED` | **Info（蓝）** | 过程态，离线队列带轻量图标区分 |
| `TODO` / `DISPOSED` / `CANCELLED` / `ARCHIVED` | **Neutral（灰）** | 弱化展示，不抢主视线 |

### 2.3 排版、数字与间距铁律
* **数字与财务金额**：全站强制 `font-variant-numeric: tabular-nums`（Flutter 对应 `FontFeature.tabularFigures()`）；金额、头数、面积、偏差列一律**右对齐**；预算超支用 `Danger`、节支用 `Success`。
* **敏感字段占位**：后端脱敏隐藏 `purchase_cost` 或 `LABOUR` 时，前端不渲染“0.00”假数值，无权查看直接隐藏列/卡片或展示锁形权限提示。
* **间距刻度**：Web 遵循 `8 / 12 / 16 / 24px`；Flutter 严格沿用 `MoxtonSpacing`（内联 `4/8`，布局 `12/16/24`，页边距 `20`）。

---

## 3. Web 管理端标准组件收口规范（统一到 `naive-ui`）

打磨阶段停止手写裸 `<table>`、`<input>`、`<select>` 与 `.btn`，在 `apps/web_admin/src/components/ui/` 沉淀 **5 个标准底座组件**（并写入 `AGENTS.md` 强制后续新页复用），同步补全 `src/styles/theme.ts` 对 `Button`、`DataTable`、`Modal`、`Drawer`、`Tag`、`Tabs`、`Form` 的全局 `themeOverrides`：

| 标准组件 | 封装载体（`naive-ui`） | 统一规范要求 |
| :--- | :--- | :--- |
| **`MPageShell.vue`** | 页头 + 操作栏 + 筛选栏 + 内容区 | 统一页面标题层级、右上角主 CTA 最多 1 个、筛选栏左对齐 + 重置/刷新靠右、支持响应式折叠 |
| **`MDataTable.vue`** | `NDataTable` + 统一空态/骨架屏 | 统一样式表头、斑马纹/悬停高亮、数值列自动右对齐、财务/预算表支持首列固定（`fixed: 'left'`）与底部汇总行 |
| **`MFormDrawer.vue` / `MConfirmModal.vue`** | `NDrawer`（表单）/ `NModal`（高危确认） | **复杂新建/编辑（任务、固定资产、成员权限、预算行）一律改用右侧抽屉**（不遮挡列表上下文）；删除/作废/覆盖确认用紧凑 `NModal`；内置统一 `NForm` 校验与提交 loading 防连点 |
| **`MStatusTag.vue`** | `NTag` | 只接收业务状态枚举值，内部按第 2.2 节统一映射颜色与双语文案，禁止页面里散写颜色类名 |
| **`MPermBadge.vue`** | `NTag` + `NTooltip` | 用于成员列表清晰展示模块权限覆盖（如“财务全权”“可看敏感财务”“仅本人任务”） |

* **强制测试锚点纪律**：重构替换控件时**必须保留原有 `data-testid`**，确保 M0–M3 已有 Playwright E2E 零改动直接回归验底。

---

## 4. Flutter App 交互与 UI 打磨规范（结合 OpenUI 移动端案例）

Flutter 端打磨时参考 **OpenUI 优秀移动端 App 案例**，但始终服务于**澳洲牧场单手、户外、弱网**三大真实场景：

1. **参考 OpenUI 吸收的 5 类交互范式**：
   * **底部半屏弹层（Modal Bottom Sheet）替代整页跳转**：机械快速报修、畜群异动登记、任务打卡完工与耗材填报优先使用带拖拽手柄的 Bottom Sheet，减少页面层级跳跃。
   * **单手底部主操作栏（Sticky Bottom CTA）**：主提交/打卡/拍照按钮固定在屏幕下半区拇指热区，触控目标高度 `>= 48dp`（兼容戴手套或颠簸车内操作）。
   * **清晰卡片信息层级（最多 3 层）**：列表卡片只保留「标题 + 状态胶囊」「关键副信息（草场/畜群/计划日期）」「右侧主数值或快捷操作」，次要字段收进详情页，杜绝信息拥挤。
   * **可感知的离线与同步微交互**：顶部或列表头部用轻量 Pill 展示离线队列状态（如“2 条待同步 · 3 张照片排队中”），支持一键手动重试、单条展开看失败原因（区分“网络待重试”与“业务冲突需处理”）。
   * **即时反馈与防误触**：加载态优先用柔和骨架屏（`MoxtonColors.shimmer`）替代整屏转圈；空态配简洁插画/图标 + 明确主引导按钮；删除/作废/盘点确认加触觉反馈与二次确认。
2. **明确不照搬的雷区**：
   * 不做花哨重渐变、玻璃拟态叠层或高频复杂动效（户外反光看不清且耗电）；
   * 不破坏既有 V1 固定三 Tab 导航结构（「牧场 / 报告 / 我的」及 V2 二级入口），保证老用户升级零学习成本。

---

## 5. 打磨阶段执行顺序（M4 完成后按批推进）

为控制每轮改动可控、可回归，按以下 **4 批** 交给 Codex 执行（每批只改样式与组件，**不改后端接口逻辑**）：

1. **Batch 1（Web 底座收口）**：补全 `apps/web_admin/src/styles/theme.ts` 的 Naive UI 全量 `themeOverrides`，新建 5 个标准底座组件（`MPageShell`、`MDataTable`、`MFormDrawer`、`MConfirmModal`、`MStatusTag`），写入 `AGENTS.md`。
2. **Batch 2（Web 核心业务页换皮 · 第一组）**：重构「成员与权限」「业务线」「草场与畜群」「固定资产」4 页，跑通 M0 + M1 定向 E2E 验证零回归。
3. **Batch 3（Web 核心业务页换皮 · 第二组）**：重构「任务中心」「财务预算网格」「待审流水审核台」「经营收支 BvA 看板」4 页，跑通 M2 + M3 定向 E2E 验证零回归。
4. **Batch 4（Flutter 交互精修）**：对照选定的 OpenUI 参考案例，统一精修 Flutter V2 资产报修、畜群异动、任务待办/打卡 Bottom Sheet 与离线同步状态条，最后随真机联调一并验收。
