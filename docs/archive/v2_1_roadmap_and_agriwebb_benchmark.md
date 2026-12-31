# Moxton Ranch · AgriWebb 竞品对标、V2.1 演进路线与澳洲官方接口对接规划

> **定位**：基于对 Blade Farming（Powered by AgriWebb）全模块的实测观察及官方牧场主功能体系，梳理 Moxton Ranch 的差异化护城河、V2.0 地图分区精修方案、V2.1 高 ROI 演进规划，以及 V2.2 澳洲官方 `myMLA / eNVD / NLIS` 开放接口的资质申请指南。

---

## 1. 竞品对标：取长补短（Moxton Ranch vs. AgriWebb）

### 1.1 AgriWebb 值得借鉴的核心亮点
| 模块 | AgriWebb 成熟做法 | 对 Moxton 的借鉴价值 |
| :--- | :--- | :--- |
| **Farm Map（地图主控台）** | 浏览态与编辑态彻底分离；顶栏单行工具条（`Filters` / `Insights` 12 种着色图层 / `Tools` / `Search` / 可折叠右侧列表抽屉）；草场仅叠 `名称+面积` 与深色圆角畜群头数胶囊（含类别/停药期角标）；点草场弹出左概览卡（含 DSE / `DSE/ha`）+ 右侧 `Mobs / Grazing / History` 选项卡 | **极高（V2.0 精修即可落地）**，现有 V2 数据已满足 80% 以上，几乎无需改后端 |
| **Calendar（全场聚合日历）** | 按颜色同屏聚合牲畜记录（紫）、农场任务（橙）、人员排班/备忘（深灰）、降雨量（蓝），支持周/月切换及按事件与人员过滤 | **高（V2.1 优先）**，极大提升农场主全局掌控感 |
| **Livestock & Reports（回溯与对账）** | 列表支持 `Today` 任意历史日期存栏快照；报表中心按业务场景卡片化，核心提供 `Livestock reconciliation`（存栏对账表） | **高（V2.1 优先）**，现有不可变 `livestock_movements` 天然支持回算 |
| **Inventory + 停药期红标 `W`** | 兽药/饲料/农化三类库存，记录批号、效期、`Meat WHP`（肉类休药期）与 `ESI`（出口屠宰间隔期）；用药自动扣库、摊成本，并在地图自动亮起红色 `W` 角标防误卖 | **高（V2.1 核心合规卖点）**，直击澳洲出口肉羊/肉牛合规审计痛点 |
| **地图拖拽转群 & eNVD / NLIS** | 牧场主账号可在地图拖拽畜群气泡转场；通过 `myMLA` 绑定 `LPA eNVD` 生成电子转运声明并核销销售，个体管理直连 `NLIS` | 拖拽转群放 **V2.1**；官方 `eNVD / NLIS` 放 **V2.2**（需提前启动资质申请） |

### 1.2 Moxton Ranch 已有优势（必须持续放大）
1. **原生自研 IoT 硬件闭环**：测毛仪（微米细度/报告直出）+ 视觉数羊仪（自动盘点观测回填存栏）直接挂在地图与畜群上，摆脱纯手工录入与第三方扫描棒依赖。
2. **全盘经营预算与 BvA 财务引擎（M3）**：AgriWebb 仅在高价套餐提供生产侧 `Cost of Production` / `Gross Margin`，不覆盖全牧场财年预算与现金 BvA；Moxton M3 直接整合「澳洲模板 + 驱动预算 + 任务/买卖转流水 + 现金 BvA」。
3. **精细正交权限与友好定价空间**：`finance.sensitive` 严格隔离人工薪资（`LABOUR`）、`task.scope=assigned_only` 保障多层级雇工协作，且不受“按牛羊头数收高额年费”模式束缚。

---

## 2. V2.0 地图分区页精修蓝图（零后端改动即可实施）

> 建议在 M4 层级 A 收官后，作为 Web 端地图专项精修落地于 `ZonesPage.vue` / `BoundaryMap.vue`：

1. **读写分离**：默认进入地图页为纯浏览作战态，顶栏仅保留 `筛选`、`着色图层`、`搜索草场`、`编辑地图`（切换至边界绘制模式）、`右侧清单抽屉展开/收起`。
2. **草场叠层精简**：多边形居中展示 `草场名 · 面积 ha`，内部叠放深色圆角**畜群头数气泡**，并保留突出 Moxton 特色的**测毛仪 / 数羊仪在线点位徽标**。
3. **4 种着色图层（仿 `Insights`）**：
   * `分区多色`（现有 8 色）
   * `按业务线着色`（`enterprise_id`）
   * `按土地用途着色`（`land_use`）
   * `载畜率热力着色`（前端实时计算 `Σ(quantity × dse_per_head) / area_ha`）
4. **草场双区详情抽屉**：顶部/左侧 2 张汇总卡（基础属性 + 总头数 / 总 DSE / `DSE/ha`），下方 3 个 Tab：「当前畜群（附快捷登记异动）」「关联任务（附快捷派单）」「近期动态（异动 + 任务时间线）」。
5. **右侧可折叠列表抽屉**：默认收起不占地图面积，展开后支持按「草场 / 畜群 / 设备 / 任务」快速检索并定位地图中心。

---

## 3. V2.1 高 ROI 演进规划（下一迭代三件套）

| 优先级 | 模块 | 核心能力范围 | 底层复用度 |
| :---: | :--- | :--- | :--- |
| **P0** | **牧场聚合日历** | 月/周视图聚合展示 `farm_tasks`（橙）、`livestock_movements`（紫）、人员排班/备忘（灰）、降雨量（蓝），支持按类型与成员过滤 | 极高（复用 M1/M2 表 + 轻量 `farm_notes`） |
| **P0** | **存栏对账与快照 + 拖拽转群** | `Livestock` 支持按日期回溯历史存栏；新增 `Livestock Reconciliation`（期初+出生+购入-售出-死亡=期末）对账报表；地图支持拖拽畜群气泡直接生成 `TRANSFER` 异动 | 极高（直接基于不可变 `livestock_movements`） |
| **P1** | **农资/兽药库存与停药期告警** | 新建 `farm_inventories` 与领用/施用记录（支持 `Meat WHP` 与 `ESI` 天数、批号、效期）；给畜群施药自动扣库存、算头均成本并向财务生成待审流水；处于停药期内的畜群在地图与列表自动展示红色 `W` 告警角标 | 中（新增 2 张轻量表，复用 M3 财务流水） |

*(注：重度放牧模型如 `FOO` 饲草量、牧草能量 `MJ ME/kg DM` 与 `zone_season_plans` 年度轮作计划，按需排入 V2.1 后期或 V2.2。)*

---

## 4. V2.2 澳洲官方接口对接指南（`myMLA` / `LPA eNVD` / `NLIS`）

澳洲的 `myMLA`、`LPA / eNVD` 与 `NLIS`（含最新的 NLIS Database Uplift API）均由 **Integrity Systems Company（ISC，Meat & Livestock Australia 旗下全资子公司）** 统一运营与审批。

### 4.1 账号关系（先理清，避免走弯路）
* **软件厂商（Moxton）**：申请接入 ISC Developer Portal **不需要**个人 `myMLA` 账号，以公司/软件供应商身份注册即可。
* **终端客户（澳洲农场主）**：需要在 Moxton 内授权绑定其有效的 `myMLA` 账号（并已关联名下 PIC、LPA 与 NLIS 账户），方可代表牧场提交 `eNVD` 或上报 `NLIS` 移动记录。

### 4.2 官方入口与联系渠道
* **ISC API 总入口与流程说明**：`https://www.integritysystems.com.au/about/api/`
* **eNVD 开发者门户（v2.1 文档）**：`https://envddeveloper.integritysystems.com.au/`
* **官方技术对接邮箱**：`developersupport@integritysystems.com.au`（ISC 集成分析对接：`pquigley@integritysystems.com.au`）
* **ISC 客服支持**：`info@integritysystems.com.au` / `1800 683 111`（澳洲东部时间）

### 4.3 官方 7 步资质申请与认证流程
1. **Step 1 · 开发者门户注册（Registration）**
   在 ISC Developer Portal 提交公司信息、技术联系人、拟申请的接口角色/权限（如 Producer / On-farm Management System 侧的 `eNVD`、`NLIS`），签署 Developer Portal Terms of Use。ISC 审核通过后开通文档访问权限。
2. **Step 2 · 沙盒开发与测试（Development & Testing）**
   获取 ISC 分配的 Sandbox 环境与测试凭据，完成 `myMLA` OAuth/授权流、`eNVD` 创建/提交/核销或 `NLIS` 上传接口联调，整理完整的功能与异常处理测试报告。
3. **Step 3 · 提交系统接入正式申请（Application Submission）**
   向 ISC 提交 `API System Access Application`，包含：技术架构与安全控制说明、测试场景与结果报告、生产部署方案及用户技术支持流程。
4. **Step 4 · 技术安全评审与在线演示（Assessment & Live Demo）**
   ISC 审核安全与技术文档，并要求供应商进行 **Live Demo（实时联调演示）** 并回答技术问询；按反馈完成整改。
5. **Step 5 · 签署正式授权协议（Agreement & Approval）**
   通过评审后，ISC 下发正式 `API System Access / Licence Agreement`，双方会签。
6. **Step 6 · 开通生产凭据（Production Access）**
   ISC 发放生产环境 API Credentials，核验安全配置并接入运行监控。
7. **Step 7 · 持续合规维护（Ongoing Compliance）**
   遵循标准协议要求，跟进 ISC 接口升级（特别是 `NLIS Database Uplift` 新版 API 规范）与客户支持。

### 4.4 建议现在就开始准备的动作（前置窗口期）
* **立刻可启动（零代码成本）**：先用公司正式域名邮箱（如 `@moxton.ai`）注册 ISC Developer Portal 并邮件联系 `developersupport@integritysystems.com.au`，说明 Moxton Ranch 是面向澳洲牛羊牧场的农场管理与硬件 SaaS（On-farm Management System），提前拿到 **eNVD v2.1** 与 **NLIS Uplift** 的最新接口文档与 Sandbox 权限，把商务审核周期和 V2.0/V2.1 开发并行消化掉。
* **数据字段提前兼容**：在牧场设置表（`ranches`）中预留澳洲牧场必填的 **`PIC`（Property Identification Code，8 位牧场识别码）** 字段，后续对接 eNVD/NLIS 时可直接复用。
