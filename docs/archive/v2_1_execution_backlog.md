# Moxton Ranch V2.1 · 分阶段研发任务包与验收清单（Codex 执行蓝图）

> **前置基线**：V2.0（M0–M3 全端开发、Web 全站 Naive UI 重构、M4 层级 A 本地验收）已全部绿灯合并至 `main`（最新迁移为 `000016_v2_finance.sql`）。
> **V2.1 核心目标**：把 **数羊仪硬件优势** 与 **AgriWebb 成熟牧场体验** 深度融合，落地 4 个高价值闭环：
> 1. **M5**：数羊仪 4 大业务场景闭环（盘点转群 / 校准 / 买卖留证 / 回填任务）+ Web 地图作战主控台升级（含拖拽转群与准实时流向）；
> 2. **M6**：牧场聚合日历 + 存栏历史快照与澳洲标准存栏对账报表（`Livestock Reconciliation`）；
> 3. **M7**：兽药/饲料/农资库存 + 自动停药期（`Meat WHP` / `ESI`）与地图红色 `W` 合规告警；
> 4. **M8**：V2.1 联调验收 + Flutter App 全量参照 OpenUI 精修（Batch 4）。
>
> **执行纪律**：沿用 M0–M3 验证成功的拆分模式——每个里程碑按 **A（SQL + Go 后端 + OpenAPI）→ B（Web + 定向 `data-testid` E2E）→ C（Flutter 无头测试）** 推进；纯 Web 前端任务可开独立 `git worktree` 与后端/Flutter 零冲突双开。

---

## M5：数羊仪业务闭环 + Web 地图作战主控台升级

### 1. 业务目标
彻底打通 `plugin_ai_camera` 孤立计数与牧场核心业务（地图/畜群/任务/财务）的断层，实现：**现场员工操作数羊仪盘点并确认“A 分区 → B 分区”转群后，牧场主在 Web 地图页无需手动刷新即可看到头数变化、转场流向箭头与数羊视频凭证。**

### 2. 具体交付项

* **数据库迁移（`000017_v2_1_camera_transfer_and_notes.sql`）**：
  1. `livestock_movements` 扩展可选字段：
     * `from_zone_id uuid`、`to_zone_id uuid`（复合外键 `(ranch_id, from_zone_id)` / `(ranch_id, to_zone_id)` 指向 `zones(ranch_id, id) ON DELETE RESTRICT`）；
     * `target_task_id uuid`（复合外键 `(ranch_id, target_task_id)` 指向 `farm_tasks(ranch_id, id) ON DELETE SET NULL`，用于记录数羊仪回填任务）；
     * 新增索引 `idx_livestock_movements_zones_date(ranch_id, event_date DESC, to_zone_id)`。
  2. `ranches` 表预留可选字段 `pic varchar(16) NOT NULL DEFAULT ''`（澳洲 8 位牧场识别码 Property Identification Code，供未来 V2.2 对接 eNVD/NLIS）。
  3. 新建 `farm_notes` 表（供 M6 聚合日历使用）：`id uuid PK`、`ranch_id uuid`、`note_date date NOT NULL`、`note_type text CHECK(note_type IN ('NOTE','LEAVE','RAINFALL'))`、`title varchar(120)`、`content varchar(500)`、`rainfall_mm numeric(6,1) CHECK(rainfall_mm >= 0)`、`related_user_id uuid`、`created_by uuid`、`deleted_at timestamptz`、`created_at`、`updated_at`。

* **M5-A · Go 后端与 OpenAPI**：
  1. **增强 `POST /api/v2/ranches/:ranchId/flocks/:flockId/movements`**：
     * 支持可选传入 `from_zone_id`、`to_zone_id`（必须校验归属当前牧场且未软删）；
     * 当 `event_type = 'TRANSFER'` 时，`to_zone_id` 必填（若未传 `from_zone_id` 则默认取当前 `flocks.zone_id`），同事务原子更新 `flocks.zone_id = to_zone_id`；
     * 当 `source_ref_type = 'CAMERA_SESSION'` 时，支持 4 种业务用途：
       * **换草场转群**（`event_type = 'TRANSFER'` + `to_zone_id`）：同事务校准存栏并变更 `flocks.zone_id`；
       * **常规盘点校准**（`event_type = 'COUNT_ADJUST'`）：仅校准存栏；
       * **卖羊装车 / 买羊卸车**（`event_type = 'SALE'` / `'PURCHASE'`）：按实测头数扣减/增加存栏，并沿用 M3 事务联动自动生成待审财务流水（可选填 `unit_price`/`total_amount`），保留数羊仪场次引用作视频凭证。
  2. **数羊仪回填任务实干头数**：
     * 新增 `POST /api/v2/ranches/:ranchId/tasks/:taskId/apply-camera-count`（需 `task:operate` + `assigned_only` 隔离校验）：传入 `source_ref_id`（设备 ID）、`source_ref_key`（场次 key），服务端读取该场次 `total` 原子更新 `farm_tasks.actual_qty`，并在 `task` 记录/审计中保留数羊仪来源（防跨牧场设备与已取消任务误写）。
  3. **地图聚合态势接口**：
     * 新增 `GET /api/v2/ranches/:ranchId/zones/map-summary`（需 `asset:read`）：单次高效返回各草场的畜群汇总（总头数、总 DSE、`dse_per_ha`、畜群摘要）、设备在线点位，以及**最近 72 小时内的转场流向边**（`from_zone_id`、`to_zone_id`、`flock_id`、`flock_name`、`headcount`、`source_ref_type`、`source_ref_id`、`source_ref_key`、`event_date`、`created_at`）。
  4. 同步更新 OpenAPI 契约与 `ranch_zone/service.go` 的空牧场删除校验（补充 `farm_notes`）。

* **M5-B · Web 地图作战主控台升级（`ZonesPage.vue` / `BoundaryMap.vue`，可独立 worktree 并行）**：
  1. **读写分离**：默认进入地图为全屏浏览作战态，顶栏单行工具条仅放：`筛选`、`着色图层`、`搜索草场`、`编辑地图`（点击进入边界绘制模式）、`右侧清单抽屉开关`。
  2. **草场叠层与 4 种着色图层**：
     * 多边形居中显示 `草场名 · 面积 ha`，内部叠放深色圆角**畜群头数气泡**（图标 + 头数）及**测毛仪/数羊仪在线徽标**；
     * 顶栏切换 4 种着色：① 分区 8 色（默认）、② 按业务线着色（`enterprise_id`）、③ 按土地用途着色（`land_use`）、④ 载畜率热力着色（`DSE / ha`）。
  3. **地图交互闭环**：
     * 点击草场滑出右侧 `MFormDrawer` 双区详情（基础属性 + 总头数/总 DSE/`DSE/ha` 汇总卡 + 「当前畜群 / 关联任务 / 近期动态」3 个 Tab，附快捷登记异动与快捷派单入口）；
     * 支持**拖拽畜群气泡到目标草场**弹出紧凑确认条直接生成 `TRANSFER` 转场；
     * 在地图上绘制**最近 72 小时 `A → B` 转场流向虚线箭头**，标注头数与“数羊仪实测”徽标，点击箭头弹出详情与录像回放入口；
     * 开启 **20 秒静默轮询** `map-summary`（页面不可见时暂停），检测到新转场或数羊仪盘点确认时自动刷新气泡位置并在右上角弹出轻量提示。
  4. 全部采用 Naive UI 标准组件并补齐稳定英文 `data-testid`。

* **M5-C · Flutter 数羊仪业务应用抽屉（`plugin_ai_camera` + `ranch_data`）**：
  1. 在 `camera_page.dart` 已归档/已保存场次卡片增加 **「应用本次计数」** 主入口按钮；
  2. 点击弹出半屏 Bottom Sheet，自动带出数羊仪实测 `total`，提供 **4 个高频动作**：
     * **换草场转群**（选羊群 + 选目标草场 B，默认带出原草场 A）；
     * **常规盘点校准**（选羊群，展示账面头数 vs 实测头数差值）；
     * **卖羊装车 / 买羊卸车**（选羊群、选买/卖、可选填单价或总价）；
     * **回填任务实干头数**（选当前牧场 `TODO`/`IN_PROGRESS` 任务，将 `total` 填入 `actual_qty`）。
  3. 支持弱网/离线入 Drift 队列按 `client_uuid` 幂等重放。

### 3. 验收标准（正/负向必测）
* **正向**：数羊仪场次（`total=350`）在 Flutter 确认「换草场转群 A → B」→ `flocks.zone_id` 变为 B、`quantity` 更新为 350、`livestock_movements` 落账带 `from_zone_id=A, to_zone_id=B` → Web 地图 20 秒内静默刷新展示 B 分区气泡与 `A → B` 流向箭头。
* **负向**：跨牧场 `to_zone_id` / `device_id` 返回 `400/404`；`assigned_only` 工人尝试回填他人任务返回 `403/404`；同一数羊场次重复确认返回 `409` 或按 `client_uuid` 幂等重放不重复加减头数。

---

## M6：牧场聚合日历 + 存栏历史快照与对账报表

### 1. 具体交付项
* **M6-A · Go 后端与 OpenAPI**：
  1. `GET/POST/PATCH/DELETE /api/v2/ranches/:ranchId/notes`（`farm_notes` 增删改查，支持 `NOTE` / `LEAVE` / `RAINFALL` 降雨量记录）；
  2. `GET /api/v2/ranches/:ranchId/calendar?from=YYYY-MM-DD&to=YYYY-MM-DD&types=...&user_id=...`：聚合返回区间内的任务（`farm_tasks`）、畜群异动（`livestock_movements`）与场务备忘/降雨（`farm_notes`），严格按模块权限与 `assigned_only` 过滤；
  3. 增强 `GET /api/v2/ranches/:ranchId/flocks?as_of=YYYY-MM-DD`：当传入历史日期 `as_of` 时，基于不可变 `livestock_movements` 精确回算该日期结束时的每群存栏头数与当时所在 `zone_id`；
  4. 新增 `GET /api/v2/ranches/:ranchId/reports/livestock-reconciliation?from=...&to=...&enterprise_id=...`：按羊群/业务线输出澳洲标准存栏对账明细（`opening_head`、`births`、`purchases`、`sales`、`deaths`、`adjustments`、`closing_head`），确保 `opening + births + purchases - sales - deaths + adjustments === closing`，并支持 `format=csv` 导出。
* **M6-B · Web 端（全量 Naive UI + 底座组件）**：
  1. 新增「牧场日历」页（`CalendarPage.vue`）：月/周视图切换、左侧彩色事件过滤栏（紫=牲畜、橙=任务、蓝=降雨、灰=休假/备忘）、单日多事件折叠展开、点击滑出右侧 `MFormDrawer` 详情，支持快速新增备忘/降雨记录；
  2. `LivestockPage.vue` 顶部新增 `as_of` 历史日期选择器（默认今天，选历史日期时横幅标明“历史快照模式”并只读展示）；
  3. 新增「存栏对账报表」Tab/弹窗（按财年区间一键汇总 + 一键导出 CSV）。
* **M6-C · Flutter 端**：
  * 轻量「牧场日程」视图（聚合本人任务 + 近期异动 + 降雨/备忘，只读加快速记一条降雨/备忘）。

### 2. 验收标准（正/负向必测）
* **正向**：连续录入期初 1000、出生 +120、购入 +80、售出 -200、死亡 -15、盘点 -5 → `as_of` 回溯中间任意日期头数精确匹配，期末对账 `opening + net_delta === closing = 980` 误差为 `0`。
* **负向**：`task.scope=assigned_only` 用户请求 `/calendar` 不得泄漏他人任务；`asset.level=none` 用户请求 `/calendar` 不得返回任何畜群异动；`from > to` 返回 `400`。

---

## M7：兽药/饲料/农资库存与停药期红标 `W`

### 1. 具体交付项
* **数据库迁移（`000018_v2_1_inventory_and_whp.sql`）**：
  1. 新建 `farm_inventories` 表：`id uuid PK`、`ranch_id uuid`、`category text CHECK(category IN ('LIVESTOCK_TREATMENT','FEED','PADDOCK_INPUT'))`、`name varchar(120)`、`batch_no varchar(64)`、`expiry_date date`、`container_size numeric(12,4)`、`unit varchar(16)`、`remaining_qty numeric(12,4) CHECK(remaining_qty >= 0)`、`low_stock_threshold numeric(12,4)`、`cost_per_unit numeric(14,4)`、`meat_whp_days integer NOT NULL DEFAULT 0 CHECK(meat_whp_days >= 0)`、`esi_days integer NOT NULL DEFAULT 0 CHECK(esi_days >= 0)`、`is_active boolean`、`created_at`、`updated_at`（`UNIQUE(ranch_id, id)`）。
  2. 新建 `inventory_applications` 表：`id uuid PK`、`ranch_id uuid`、`inventory_id uuid`（复合 FK 指向 `farm_inventories`）、`client_uuid uuid`（牧场内部分唯一索引）、`target_type text CHECK(target_type IN ('FLOCK','ZONE'))`、`target_id uuid NOT NULL`、`applied_date date NOT NULL`、`quantity_used numeric(12,4) CHECK(quantity_used > 0)`、`total_cost numeric(14,2)`、`whp_expires_at date`、`esi_expires_at date`、`synced_tx_id uuid`（复合 FK 指向 `finance_transactions`）、`notes varchar(255)`、`created_by uuid`、`created_at`。
* **M7-A · Go 后端与 OpenAPI**：
  1. `GET/POST/PATCH/DELETE /api/v2/ranches/:ranchId/inventories`（`asset:read/operate/admin` 控制；若调用方无 `finance:read` 权限，服务端脱敏隐藏 `cost_per_unit` 与库存总价值）；
  2. `POST /api/v2/ranches/:ranchId/inventories/:invId/apply`：同事务原子执行：① 行锁检查 `remaining_qty >= quantity_used` 并扣减库存（不足返回 `409 INSUFFICIENT_STOCK`）；② 计算 `whp_expires_at = applied_date + meat_whp_days` 与 `esi_expires_at = applied_date + esi_days`；③ 自动算 `total_cost`（`decimal` + `RoundHalfUp(2)`）并生成一条 `PENDING_REVIEW` 财务流水回填 `synced_tx_id`（按 `client_uuid` 幂等防重）；
  3. 在 `GET /flocks` 与 `GET /zones/map-summary` 中自动汇总并返回 `in_withholding`（布尔）与 `withholding_until`（取该畜群有效施药记录中 `GREATEST(whp_expires_at, esi_expires_at) >= CURRENT_DATE` 的最大到期日）；
  4. 同步补全 `ranch_zone/service.go` 空牧场删除检查清单（覆盖 `farm_inventories`、`inventory_applications`）。
* **M7-B · Web 端**：
  1. 新增「农资与药品」页（`InventoryPage.vue`）：兽药疫苗 / 饲料 / 草场农化 3 个 Tab，顶部充足/低库存/即将过期 KPI 摘要条联动筛选，`MFormDrawer` 录入与施用记录；
  2. **停药期红标 `W` 联动**：在地图页畜群气泡和 `LivestockPage.vue` 列表上，对 `in_withholding = true` 的羊群展示醒目红色 `W` 徽标（悬停显示到期日）；登记卖羊（`SALE`）时若羊群仍在停药期内，弹出红色合规警告确认框。
* **M7-C · Flutter 端**：
  * 现场施药/投喂离线记录（复用 Drift 队列，支持扫码/选药品、填用量、选羊群/草场，联网幂等提交）+ 羊群列表红色 `W` 停药期提醒。

### 2. 验收标准（正/负向必测）
* **正向**：新建驱虫药（库存 100L，单价 50 AUD/L，Meat WHP 14 天，ESI 21 天）→ 给某羊群施用 10L → 库存扣至 90L、财务工作台生成 500.00 AUD 待审流水、地图与羊群列表立即亮起红色 `W` 且到期日为 `applied_date + 21 天`。
* **负向**：超库存扣减返回 `409 INSUFFICIENT_STOCK`；重复 `client_uuid` 提交幂等返回原记录不二次扣库/不二次生成流水；无 `finance:read` 权限请求库存列表自动隐藏成本单价。

---

## M8：V2.1 联调验收 + Flutter App 全量 OpenUI 交互精修（Batch 4）

### 1. 执行内容
1. **Flutter App 全量视觉与交互精修（对齐 `docs/v2_ui_design_system.md` 第 4 节 + 选定 OpenUI 参考案例）**：
   * 统一精修「数羊仪应用计数 Bottom Sheet」「资产报修」「畜群异动与停药期 `W`」「任务打卡」「财务记账与预算卡」「农资施用」「牧场日程」全部页面；
   * 严格执行单手拇指热区（`>= 48dp` Sticky Bottom CTA）、3 层信息卡片、柔和骨架屏、可感知的离线同步队列 Pill。
2. **全链路验收与发版**：
   * 补跑 M5–M7 定向 Go 集成测试、Web Playwright E2E 与 Flutter 无头测试；
   * 执行生产脱敏快照迁移演练（`000001`–`000018`）与宝塔生产灰度上线。
