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

## 3. Web 管理端高级感与防眩晕布局规范（统一到 `naive-ui`）

### 3.1 总基调：高级、克制、一眼看懂、不晕
面向澳洲农场主与牧场管理员，**高级感来自“清晰的信息层级、克制的留白与贴合业务的视图”，绝不来自炫技、花哨渐变或高密度堆砌**：
* **一屏只给 1 个视觉焦点**：页面遵循「顶部 3 秒摘要条（可选，3–4 张轻量 KPI 卡）→ 中间主视图（卡片/看板/图表/表格）→ 右侧详情抽屉」三段式节奏，禁止满屏塞满边框、仪表盘和深色网格线。
* **信息降维与防眩晕**：表格默认控制在 **5–6 列以内**，用**双行主副信息**（首行加粗名称，次行浅灰副标题如草场/编号）替代横向拉出十几列；去掉竖向表格边框，改用 `1px solid #ECEAE4` 极浅横分割线、统一 `10–12px` 卡片圆角与充足留白。
* **高频操作直觉化**：新建、编辑、审核流水、看任务照片统一用右侧滑出 `Drawer`（保留左侧列表上下文，不跳页不丢位置）；点击顶部 KPI 卡片直接联动下方筛选，减少满屏下拉框。

### 3.2 分页面视图形态规划（打破“万物皆列表”）

| 业务页面 | 推荐主视图与交互形态 | 防晕与易读红线 |
| :--- | :--- | :--- |
| **草场与畜群** | **分区卡片网格 + 右侧详情抽屉**：卡片带 8 色分区竖条、面积、当前载畜量进度条；点选卡片右侧滑出该草场畜群与近期异动 | 每张卡片最多显示 3 个核心指标；支持一键切换紧凑表格做批量核对 |
| **固定资产** | **顶部状态摘要条 + 图文卡片/表格双视图**：默认展示实拍缩略图、设备名、状态胶囊与维保提醒；财务对账时可切回紧凑表格 | 无实拍图用统一线条占位图，不留破图或杂乱留白 |
| **任务中心** | **看板（Kanban）/ 列表双视图切换**：按「待办 / 进行中 / 待验收 / 已完工」分列，卡片透出天气敏感图标、关联草场与负责人；点开右侧抽屉看照片与耗材 | 看板单卡最多 3 行信息；不强制拖拽，支持卡片/抽屉一键推进状态 |
| **财务与 BvA** | **Bento 顶部 KPI + ECharts 趋势图 + 嵌入式偏差表**：顶部 3–4 张大字号汇总卡，中段月度 Actual vs Budget 对比图，底部预算表行内嵌入轻量偏差色条 | 图表采用暖纸面同色系、去重网格线；超支用红、节支用绿，数字全右对齐 |
| **成员与权限** | **分组名片列表 + 权限矩阵抽屉**：头像 + 姓名/邮箱双行排版，模块权限用精简胶囊展示；编辑时右侧滑出直观权限矩阵 | 禁止在列表页平铺一堆复选框，把复杂勾选全部收进抽屉 |

### 3.3 5 个标准底座组件（统一收口至 `apps/web_admin/src/components/ui/`）

打磨阶段停止手写裸 `<table>`、`<input>`、`<select>` 与 `.btn`，在 `apps/web_admin/src/components/ui/` 沉淀 **5 个标准底座组件**（并写入 `AGENTS.md` 强制后续新页复用），同步补全 `src/styles/theme.ts` 对 `Button`、`DataTable`、`Modal`、`Drawer`、`Tag`、`Tabs`、`Form` 的全局 `themeOverrides`：

| 标准组件 | 封装载体（`naive-ui`） | 统一规范要求 |
| :--- | :--- | :--- |
| **`MPageShell.vue`** | 页头 + KPI 摘要条 + 筛选栏 + 内容区 | 统一页面标题层级、右上角主 CTA 最多 1 个、支持顶部可点击 KPI 联动筛选、筛选栏左对齐 + 重置/刷新靠右 |
| **`MDataTable.vue`** | `NDataTable` + 统一空态/骨架屏 | 去重竖边框、极浅横分割线、双行主副单元格样式、数值列自动右对齐、财务/预算表支持首列固定（`fixed: 'left'`）与底部汇总行 |
| **`MFormDrawer.vue` / `MConfirmModal.vue`** | `NDrawer`（表单/详情）/ `NModal`（高危确认） | **复杂新建/编辑/详情一律用右侧抽屉**（不遮挡列表上下文）；删除/作废/覆盖确认用紧凑 `NModal`；内置统一 `NForm` 校验与提交 loading 防连点 |
| **`MStatusTag.vue`** | `NTag` | 只接收业务状态枚举值，内部按第 2.2 节统一映射颜色与双语文案，禁止页面里散写颜色类名 |
| **`MPermBadge.vue`** | `NTag` + `NTooltip` | 用于成员列表清晰展示模块权限覆盖（如“财务全权”“可看敏感财务”“仅本人任务”） |

* **强制测试锚点纪律**：重构替换控件或切换卡片/看板视图时**必须保留原有 `data-testid`**，确保 M0–M3 已有 Playwright E2E 零改动直接回归验底。

---

## 4. Flutter App 交互与 UI 打磨规范（`21ar/open-ui` 外部参考协议）

Flutter 端在 **M8（Batch 4）** 统一精修时，以只读方式参照外部开源交互库 **`21ar/open-ui`**（clone 至主仓外只读目录如 `E:\refs\open-ui`，严禁放进业务主仓），始终服务于**澳洲牧场单手、户外强光、弱网**三大真实场景。

### 4.1 总原则：「借骨架、锁皮肤」
1. **只借交互骨架与状态机**：仅参考目标案例的触发方式（tap/swipe/drag）、锚定元素（哪些不动、哪些跟随）、拖拽预览态与释放提交态分离、快速打断/回退稳定性与收敛节奏。
2. **皮肤与工程规范一票否决**：所有色彩、圆角、间距与文字必须映射回 `packages/ranch_ui`（`moxton_theme.dart` / `moxton_components.dart`）与 `.agents/skills/moxton-flutter-ui/SKILL.md`：
   * 锁定 **深炭黑四阶表面 + 10% 品牌橙**，严禁照搬原案例的亮色背景、Hex 色值、大面积毛玻璃（`BackdropFilter`）、霓虹、高饱和渐变、花哨多色徽章、多余景深或 3D 元素；
   * 胶囊圆角锁定 **`999`**，金额/头数/微米数值强制 **`tabularFigures()`** 等宽防抖动；
   * 不更换第三方 UI 库（缺失通用交互组件统一沉淀到 `packages/ranch_ui`），所有可见文案强制走 **`.arb`** 并防英文长文案溢出；
   * 不破坏既有 V1 固定三 Tab 主导航结构，触控目标 **`>= 48 × 48 dp`**，兼容 **`1.3x`** 字体缩放与 **`MediaQuery.disableAnimationsOf(context)`**（`reduced motion` 下关闭 `overshoot` 过冲并直接切换状态）；嵌套弹窗必须保留键盘弹出时的输入框焦点与校验提示可见。

### 4.2 15 个已核验 `21ar/open-ui` 参考案例全量映射表

#### 第一组：V1 仪器感与核心交互（8 项）

| Flutter App 对应模块 | `21ar/open-ui` 案例 ID | 借用的交互骨架 | 适配 Moxton 时的裁剪要求 |
| :--- | :--- | :--- | :--- |
| **测毛仪 / 数羊仪 BLE+Wi-Fi 连接弹窗** | **Shots 0910** · DJI Mimo Device Connection Sheet | 扫描雷达 → 发现设备平滑切设备卡 → 底部连接进度与失败回退状态机 | 去掉亮色背景，套炭黑二级抬升层 + 品牌橙脉冲进度 |
| **测毛仪 31/256 档 `fl_chart` 柱状图查点** | **Shots 0888** · Fold Cash Flow Graph | 横向拖动时竖直指示线平滑吸附数据柱，顶部主数值与下方明细联动刷新 | 去掉多色徽章，数值严格 `tabularFigures()` 等宽防抖动 |
| **高密度 256 档图表防误触与吸附** | **Shots 1614** · The Outsiders Sleep Graph Slide | 高密度数据的 Tooltip 吸附与中途反向拖动回退，落点稳定 | `reduced motion` 下关闭回弹过冲（`overshoot`） |
| **历史测毛 / 数羊记录时间轴回溯** | **Shots 1827** · Habitastic Timeline Scroll | 类似游标卡尺的高精度刻度滚动，突出专业仪器感 | 保留刻度与数字缩放节奏，去掉多余景深特效 |
| **首页卫星地图 ↔ 围场/设备面板联动** | **Shots 1465** · Wolt Timer Sheet to Map Zoom | 底部面板展开/收起时上方地图相机同步平滑缩放平移，视野不遮挡 | 只借地图与 Sheet 联动节奏，忽略原案例 3D 元素 |
| **首页分区横向胶囊筛选 & 卡片切换** | **Shots 1911** · JioHotstar Bottom Filter Tab | 选中/清除多枚筛选胶囊时的平滑展开收缩 + 卡片网格轻量过渡 | 保持 `999` 胶囊圆角与炭黑描边，不做高饱和渐变 |
| **报表时间 / 批次筛选底部弹窗** | **Shots 1466** · Fold Calendar Filter Tab Swipe | 弹窗内嵌分段控制器（点选/横滑切换维度），确认后顺滑收起 | 替换绿色对勾为品牌橙主按钮，注意英文长文案防溢出 |
| **任务 / 批次编辑的二层选择弹窗** | **Shots 1288** · Honk Set Status Sheet Stack | 弹窗内拉起二级选择器时底层弹窗轻微缩退形成层次，不生硬闪跳 | 严格保留键盘弹出时的输入框焦点与校验报错可见 |

#### 第二组：V2.0 + V2.1 新业务模块（7 项）

| V2/V2.1 新增 Flutter 模块 | `21ar/open-ui` 案例 ID | 借用的交互骨架 | 适配 Moxton 时的裁剪要求 |
| :--- | :--- | :--- | :--- |
| **M5-C 数羊仪「应用本次计数」4 动作弹层** | **Shots 0423** · Quick Actions Bottom Sheet | 点击展开动作块网格，收起后退回紧凑悬浮胶囊条，手势阻尼干脆 | 去掉 `overshoot` 过冲，保持炭黑二级表面与品牌橙主按钮 |
| **M5-C 卖羊填价 / M7-C 施药剂量确认** | **Shots 1402** · Keypad to Confirm Morph | 数字录入态与二次确认态共享锚点平滑切换，返回不丢已填数值 | 保留键盘弹出时的校验提示；停药期红标 `W` 确认用 `MoxtonColors.error` 高亮 |
| **M3-C 现场财务快速记账** | **Shots 1760** · Qalta Expense/Income Flip | 顶部支出/收入胶囊切换联动分类列表与金额输入，单手录入顺滑 | 去掉原案例全屏换色与花哨动画，仅做炭黑底 + 语义色微调 |
| **M3-C 月度预算执行卡** | **Shots 1066** · Five Cents Expense Swipe | 横滑切换月份时顶部汇总数值淡入淡出、下方科目明细轻量联动 | 去掉大圆环多色装饰，数字强制 `tabularFigures()` 防抖动 |
| **M2-C 任务中心快速打卡完工** | **Shots 0381** · Clear Swipe Right to Check | 短拖取消、快滑提交 + 顶部 Toast 反馈，现场单手清任务高效 | 保留常规按钮入口防戴手套误触，去掉音效与多余弹跳 |
| **M6-C 牧场聚合日程（任务/异动/降雨）** | **Shots 0090** · Timepage Slide to Calendar | 纵向按日卡片块随手势跟手滑入与吸附，适合多类型事件分组浏览 | 关闭过度视差/景深，保留 `en_AU`（`dd/MM/yyyy`）与 `zh` 日期分组头 |
| **全局 Drift 离线同步队列与照片上传** | **Shots 1605** · Particle News Step Check | 队列逐条完成变暗、焦点平滑下移到下一条待传项，清晰暴露进度与失败项 | 去掉新手引导装饰图，改为轻量同步队列 Pill + 展开明细抽屉 |

### 4.3 M8 验收与交付纪律
* 按模块分批派活（每批指定 1–3 个 Shots ID），执行前读取 `packages/ranch_ui` 事实源、`moxton-flutter-ui` 技能与对应 `guides/shots/<ID>/DESIGN.md`；
* 完成后执行 `dart format --set-exit-if-changed`、`flutter analyze`、无头 `flutter test` 与多状态截屏验收，并在验收报告中写明引用的 Shots ID、借鉴的交互点与裁剪项。

---

## 5. 打磨阶段执行顺序（按批推进）

1. **Batch 1–3（Web 全站 Naive UI 重构，已完成）**：底座 5 组件收口 + V1/V2 全站业务页换皮 + M4 层级 A E2E 验收已合入 `main`。
2. **Batch 4（M8 · Flutter 全量 OpenUI 交互精修，待 V2.1 功能齐备后统一执行）**：按第 4.2 节 15 个 `21ar/open-ui` 案例分批精修：① 核心仪器感（`0910` / `0888` / `1614` / `1827`）→ ② 地图、筛选与高频弹层（`1465` / `1911` / `1466` / `1288` / `0423`）→ ③ 业务闭环与离线同步（`1402` / `1760` / `1066` / `0381` / `0090` / `1605`），最后随真机联调一并验收。
