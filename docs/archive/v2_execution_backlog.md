# Moxton Ranch V2.0 · M0–M4 分阶段 Codex 任务包与验收清单

> **基线文档**：`docs/moxton_ranch_v2_master_plan.md`（Rev 2.1）、`docs/v2_domain_mapping.md`、`docs/v2_finance_template_spec.md`
> **执行分工**：本清单供 Codex 按阶段逐包实现与自测；每个阶段必须通过**正向验收 + 负向/失败处理测试**后才允许进入下一阶段，**禁止并行跳过前置闸门**。

---

## M0：底座升级、正交权限拆分与业务线

### 1. 前置依赖
* `docs/moxton_ranch_v2_master_plan.md`（Rev 2.1）与 `docs/v2_domain_mapping.md` 定稿。
* 仓库现有 V1 迁移 `000001`–`000012` 与现有 `go test ./...` 基线全绿。

### 2. 具体交付项
* **数据库迁移（`000013_v2_foundation.sql`）**：
  1. `ranches` 新增 `default_currency varchar(8) NOT NULL DEFAULT 'AUD'`、`fiscal_year_start_month smallint NOT NULL DEFAULT 7 CHECK (fiscal_year_start_month BETWEEN 1 AND 12)`。
  2. `ranch_members` 新增 `module_perms jsonb NULL` + 校验函数 `ranch_module_perms_valid(jsonb)` 与 `CHECK` 约束，严格校验：
     * `iot.level ∈ {none, read, operate, admin}`
     * `asset.level ∈ {none, read, operate, admin}`
     * `task.level ∈ {none, read, operate, admin}` 且 `task.scope ∈ {all, assigned_only}`
     * `finance.level ∈ {none, read, operate, admin}` 且 `finance.sensitive ∈ {true, false}`
  3. 新建 `enterprises` 表（UUID 主键、`ranch_id uuid`、`UNIQUE (ranch_id, id)`、`category`/`unit_basis` CHECK 约束、`is_active`）。
* **Go 后端改造**：
  1. 新增 `backend/internal/platform/perms.go`：定义 `ModulePerms`、`TaskPerm`、`FinancePerm`、`PermReq`、`DefaultPermsForRole(role)`、`ResolvePerms(role, rawJSON)`、`Allows(req)` 及 `CanSeeFinanceSensitive()`。
  2. 扩展 `backend/internal/platform/http.go`：`Request` 增加 `Perms ModulePerms`；`Require` 查询 `role, module_perms` 并解析（`owner` 强制全权且 `sensitive=true`）；保留 `App.Handle` 不变，新增 `App.HandlePerm`；扩展 `pathResources`（纳入 `enterpriseId`）与 `NormalizeReferences`（纳入 `enterprise_id`）。
  3. 扩展 `backend/internal/auth_system/members.go`：成员列表/详情返回 `module_perms` 与解析后的 `effective_perms`；`PATCH /api/v1/ranches/:ranchId/members/:memberId` 支持更新 `module_perms`（`owner` 不可被降级或改写 `module_perms`）。
  4. 新增 `backend/internal/enterprise/` 模块，提供 `GET/POST/PATCH /api/v2/ranches/:ranchId/enterprises`。
  5. 同步更新 `docs/03-backend-openapi-and-sync.yaml` 及契约生成文件。
* **Web / Flutter 端**：
  * Web：成员管理页新增四角色预设一键填充 + 4 模块正交微调（含 `task.scope` 与 `finance.sensitive` 独立开关）；新增业务线管理页。
  * Flutter：登录/切牧场时拉取并缓存当前牧场 `effective_perms`（兼容 `module_perms IS NULL`）。

### 3. 正向通过条件
* V1 全部既有 Go 集成测试与 OpenAPI 契约测试零回归；存量成员（`module_perms IS NULL`）与旧邀请码行为 100% 保持兼容。
* 4 类澳新典型岗位（农场经理、兼管账家人、外聘会计、临时外包工）配置与接口权限行为与总档第 2.4 节完全一致。

### 4. 负向测试与失败处理（必测）
* **财务正交权限反向用例 1（只读敏感不可写）**：配置 `finance = { level: "read", sensitive: true }`（投资人/顾问），调用任意财务写/审核/模板配置接口必须返回 `403 FORBIDDEN`，绝不能因 `sensitive=true` 放行写操作。
* **财务正交权限反向用例 2（运营可写不可看敏感）**：配置 `finance = { level: "operate", sensitive: false }`（农场经理），`CanSeeFinanceSensitive()` 必须为 `false`，访问需 `sensitive=true` 或 `finance:admin` 的接口必须返回 `403 FORBIDDEN`。
* **任务正交权限反向用例**：`task = { level: "read", scope: "all" }` 调用完工/同步接口必须返回 `403`；`task = { level: "operate", scope: "assigned_only" }` 仅可操作本人任务，不可建/派全场任务。
* **越权与非法 JSON 防护**：尝试修改 `owner` 的 `module_perms` 返回 `403`；`admin` 修改其他 `admin` 返回 `403`；写入非法 `module_perms` JSON 结构被 OpenAPI 与 DB `CHECK` 双层拦截返回 `400/422`。

---

## M1：资产模块落地（复用 `zones` / `flocks`，数羊仪只读观测确认）

### 1. 前置依赖
* M0 全部通过；`enterprises` 表与 `App.HandlePerm` 已上线。

### 2. 具体交付项
* **数据库迁移（`000014_v2_assets.sql`）**：
  1. `zones` 扩展 `area_ha numeric(12,4) NULL CHECK (area_ha >= 0)`、`land_use varchar(24) NOT NULL DEFAULT 'PASTURE'`、`enterprise_id uuid NULL`（复合 FK 指向 `enterprises`）、`extra_json jsonb NOT NULL DEFAULT '{}'::jsonb`。
  2. `flocks` 扩展 `enterprise_id uuid NULL`（复合 FK 指向 `enterprises`）、`species varchar(16) NOT NULL DEFAULT 'SHEEP'`、`livestock_class varchar(40) NOT NULL DEFAULT ''`、`dse_per_head numeric(6,2) NULL`、`book_value_per_head numeric(12,2) NULL`。
  3. 新建 `fixed_assets` 表（含 `client_uuid` 部分唯一索引、复合 FK 指向 `zones`、`version` 乐观锁、`deleted_at`）。
  4. 新建 `livestock_movements` 表（含 `client_uuid` 部分唯一索引、复合 FK 指向 `flocks(ranch_id, id)`、`source_ref_type`/`source_ref_id`/`source_ref_key`、唯一部分索引防同一 `CAMERA_SESSION` 重复确认盘点：`UNIQUE (ranch_id, flock_id, source_ref_id, source_ref_key) WHERE source_ref_type = 'CAMERA_SESSION'`）。
* **Go 后端改造**：
  1. 扩展 `ranch_zone` 与 `livestock` 支持新字段读写，保持 V1 接口兼容。
  2. 新增 `backend/internal/fixed_asset/`：`GET/POST/PATCH/DELETE /api/v2/ranches/:ranchId/fixed-assets` 与 `POST .../fixed-assets/:assetId/report-issue`；服务端根据 `r.Perms.CanSeeFinanceSensitive()` 硬脱敏 `purchase_cost`。
  3. 扩展 `backend/internal/livestock/` 新增 `GET/POST /api/v2/ranches/:ranchId/flocks/:flockId/movements`：同事务插入异动并原子累加 `flocks.quantity`（若原 `quantity IS NULL` 则显式按规则初始化或报错，见失败处理）；支持从 `devices.camera_sessions` 发起人工确认 `COUNT_ADJUST`。
  4. `platform/http.go` 的 `pathResources` 补充 `assetId -> fixed_assets`，`NormalizeReferences` 补充 `asset_id`、`client_uuid`。
* **Web / Flutter 端**：
  * Web：固定资产台账、扩展草场/畜群表单、畜群异动审计列表与数羊仪观测人工确认弹窗。
  * Flutter：机械故障报修（离线拍照）与畜群异动提交。

### 3. 正向通过条件
* 录入 `Lal Lal V2` 样例机械/车辆/围栏与羊群/牛群后，连续执行 `BIRTH`、`PURCHASE`、`SALE`、`DEATH`、`COUNT_ADJUST`，`flocks.quantity` 与异动汇总 `SUM(headcount_delta)` 精确相等。
* `ai_camera` 新上传 `camera_sessions` 后，`flocks.quantity` 保持不变；管理员确认盘点后生成 1 条 `COUNT_ADJUST` 并准确更新存栏。

### 4. 负向测试与失败处理（必测）
* **盘点确认并发与防重**：同一 `camera_session`（`device_id + session_key`）并发发起两次确认盘点，依托 `LockRanch` 事务锁 + 部分唯一索引，第二次必须返回 `409 CONFLICT`（或按 `client_uuid` 幂等返回原记录），绝不重复扣加存栏。
* **负存栏与空存栏保护**：扣减类异动（`SALE`/`DEATH`/`COUNT_ADJUST`）导致 `flocks.quantity + headcount_delta < 0` 时，整笔事务回滚并返回明确业务错误码（如 `INSUFFICIENT_HEADCOUNT`）；`flocks.quantity IS NULL` 时执行相对增减需明确先初始化基数或允许 `COUNT_ADJUST` 显式建账（不可静默把 `NULL` 当作错误覆盖）。
* **异动审计不可变**：`livestock_movements` 不提供 `DELETE`/`PUT` 修改历史头数接口，纠错必须通过新增反向冲正记录完成。
* **敏感字段硬脱敏**：`finance.sensitive = false`（即使 `finance.level = operate` 或 `asset.level = admin`）请求 `GET /fixed-assets` 时，JSON 响应中彻底不包含 `purchase_cost` 字段；跨牧场 `zone_id` / `enterprise_id` 引用返回 `404/400`。

---

## M2：任务中心与 Flutter 离线同步闭环

### 1. 前置依赖
* M1 通过（`zones`、`flocks`、`fixed_assets`、`devices` 目标实体全部就绪）。

### 2. 具体交付项
* **数据库迁移（`000015_v2_tasks.sql`）**：
  1. 新建 `farm_tasks` 表（`target_type ∈ {ZONE, FLOCK, FIXED_ASSET, DEVICE, NONE}`、`target_id uuid`、`assignee_user_id uuid`、`client_uuid` 部分唯一索引、`version`、`deleted_at`）。
  2. 新建 `task_cost_items` 表（复合 FK 指向 `farm_tasks`，预留 `account_id uuid NULL` 与 `synced_tx_id uuid NULL`）。
* **Go 后端改造**：
  1. 新增 `backend/internal/farm_task/`：`GET/POST/PATCH /api/v2/ranches/:ranchId/tasks`、`POST .../tasks/sync-batch`、`POST .../tasks/:taskId/complete`。
  2. `pathResources` 补充 `taskId -> farm_tasks`，`NormalizeReferences` 补充 `task_id`、`assignee_user_id`、`target_id`。
  3. 严格执行**对象归属校验**：创建/更新/同步任务时，服务端必须校验：
     * 当 `target_type != 'NONE'` 时，`target_id` 必须在对应表（`zones`/`flocks`/`fixed_assets`/`devices`）存在且 `ranch_id = 当前牧场`（且未被软删/解绑）；
     * 当 `assignee_user_id != NULL` 时，该用户必须是当前牧场 `status = 'active'` 的成员；
     * 若 `enterprise_id != NULL`，必须属于当前牧场。
* **Web / Flutter 端**：
  * Web：任务列表/日历派单、完工复核。
  * Flutter：本地 SQLite 离线任务队列、断网完工录耗材、照片本地落盘并在联网后先传 OSS 再调 `sync-batch`。

### 3. 正向通过条件
* 双设备断网录入 20 条任务 + 50 张现场照，弱网重试与重复提交时 `client_uuid` 零重复、照片零丢失。
* 状态机单向推进（`TODO -> IN_PROGRESS -> DONE`），支持 `task_cost_items` 明细完整落库。

### 4. 负向测试与失败处理（必测）
* **目标对象与指派人跨牧场越权**：传入其他牧场的 `zone_id`/`flock_id`/`asset_id`/`device_id` 或非本牧场活跃成员的 `assignee_user_id`，必须返回 `400/404` 并拒绝写入。
* **成员移出后边界处理**：原指派成员被移出牧场后，其已持有的历史任务仍保留审计记录供 `admin` 重新指派，但被移出用户再次调用 `sync-batch` / `complete` 必须返回 `403/404`。
* **`assigned_only` 数据范围隔离**：`task = { level: "operate", scope: "assigned_only" }` 请求列表仅返回本人任务；直接猜 UUID 请求他人 `GET/POST .../tasks/:otherTaskId/complete` 返回 `403/404`。
* **状态冲突与部分失败**：对已 `DONE` 或 `CANCELLED` 任务重复 `complete` 需按幂等或 `409 CONFLICT` 明确处理；`sync-batch` 中单条非法记录返回明确条目级错误而不污染已成功批次的事务一致性。

---

## M3：财务核心、澳洲模板与经营收支 BvA

### 1. 前置依赖（强门禁）
* M2 通过。
* **`docs/v2_finance_template_spec.md` 已由 Codex 对照 `docs/Budget Model - Lal Lal V2.xlsx` 逐格复核并定稿**（明确工作簿映射、隐藏表剔除、取整规则与基准回算预期值）。

### 2. 具体交付项
* **数据库迁移（`000016_v2_finance.sql`）**：
  1. 新建 `finance_accounts`、`budget_plans`、`budget_lines`（`calc_mode` + `driver_type` + `driver_params jsonb` + `budget_amount`）、`finance_transactions`（全部 UUID + 复合 FK + `client_uuid` 部分唯一索引）。
  2. 为 `task_cost_items.account_id` / `synced_tx_id` 补齐指向 `finance_accounts` / `finance_transactions` 的复合外键或约束索引。
* **Go 后端改造**：
  1. 新增 `backend/internal/finance/`：模板初始化 `POST .../finance/templates/apply`、科目树、预算方案、预算行批量保存与服务端驱动重算、流水列表/录入/审核（`PENDING_REVIEW -> CONFIRMED/VOID`）、经营收支与现金 BvA 报表 `GET .../finance/reports/operating-bva`。
  2. 补齐跨模块事务编排：
     * 任务完工（`farm_task` -> `finance`）：同事务为未同步的 `task_cost_items` 生成 `PENDING_REVIEW` 流水并回填 `synced_tx_id`（防重复生成）。
     * 畜群买卖（`livestock` -> `finance`）：`PURCHASE`/`SALE` 异动同事务生成 `PENDING_REVIEW`（或按配置 `CONFIRMED`）收支流水。
  3. `pathResources` 补充 `accountId`、`planId`、`txId`。
* **Web / Flutter 端**：
  * Web：一键应用澳洲模板、科目树管理、财年预算编制网格、待审流水审核工作台（左看收据图、右改科目确认）、经营收支与现金 BvA 看板。
  * Flutter：轻量记一笔收支/拍发票、本月预算进度卡片。

### 3. 正向通过条件
* 按 `docs/v2_finance_template_spec.md` 中的 `Lal Lal V2` 基准样例灌入预算与模拟实际流水，月度与财年汇总回算误差为 **`0.00`**。
* 任务完工带耗材 -> 自动生成 `PENDING_REVIEW` -> Web 审核 `CONFIRMED` -> BvA 实际列秒级刷新；重复触发完工绝不生成第二笔流水（`synced_tx_id` 幂等保护）。

### 4. 负向测试与失败处理（必测）
* **财务正交权限全矩阵回归**：
  * `finance = { level: "operate", sensitive: false }`：列表/预算/BvA 响应中彻底不含 `section = 'LABOUR'` 与全盘汇总净利；尝试直接按 `account_id`（属于 `LABOUR`）提交预算行或流水必须返回 `403`。
  * `finance = { level: "read", sensitive: true }`：可查看含 `LABOUR` 的完整经营收支与预算，但调用 `templates/apply`、写科目、改预算、录流水、审核流水全部返回 `403`。
* **驱动参数校验与边界**：`calc_mode = 'DRIVER'` 缺少必填 `driver_params` 字段、出现负数单价/比例超界或非法 `driver_type` 返回 `400`；`month_date` 非当月 1 号或超出 `budget_plans` 财年范围返回 `400`。
* **审核状态机防护**：对已 `CONFIRMED` 或 `VOID` 流水重复 `review` 返回 `409 CONFLICT`；未关联有效 `account_id` 的待审流水不允许直接 `CONFIRMED`。

---

## M4：联调验收、生产迁移演练与正式放量

### 1. 前置依赖
* M0–M3 全部合并且自动化测试全绿；`ranch_zone/service.go` 的 `remove()` 空牧场校验清单已同步覆盖全部 V2 牧场表。

### 2. 三层分界验收标准（严格区分，不得混为一谈）

| 验收层级 | 范围与动作 | 放行门槛 |
| :--- | :--- | :--- |
| **层级 A：本地验收** | 本地 PostgreSQL + Go 后端 + Web + Flutter 模拟器/单真机全链路回归；5,000 预算行 + 5,000 流水 BvA 压测 | 所有 P0/P1 缺陷清零；权限矩阵正/反向用例 100% 通过；BvA 报表接口 P95 `< 300ms`；空牧场删除联动测试通过 |
| **层级 B：生产迁移演练（预演）** | 在独立 staging / 脱敏生产快照库演练 `000013`–`000016` 正向迁移与回滚预案；验证存量 V1 牧场、邀请码、测毛/数羊历史数据完整性 | 迁移可重复执行、零锁表超时、存量 V1 接口零报错；回滚脚本验证通过 |
| **层级 C：正式放量条件** | 宝塔生产环境（`ranchadmin.moxton.ai`）灰度上线 V2 软件模块；硬件侧遵循 `docs/15` 既定验收记录，软件上线不与未完成的真机/量产硬件集中验收强绑 | 数据库备份完成、健康检查与关键监控正常、测试牧场完成端到端冒烟（含权限脱敏与任务转财务）后逐步开放客户牧场 |

---

## P2（解耦按需阶段，不阻塞 V2.0 核心上线）

* **Xero 风格 CSV 导出**：新增 `GET /api/v2/ranches/:ranchId/finance/export/xero-csv`（要求 `finance:admin` + `sensitive:true`），按澳洲 Xero 账单/总账列头导出已 `CONFIRMED` 流水。
* **MLA 牛羊参考价缓存**：新建 `market_price_snapshots` 与定时拉取器（限流退避 + 失败降级读缓存）；对外商业展示前须向 `insights@mla.com.au` 确认书面许可。
* **Google Maps Platform Weather 缓存**：新建 `ranch_weather_cache` 按 `ranches.(latitude, longitude)` 每 6 小时刷新 7 天预报，联动 `farm_tasks.weather_sensitive` 降雨提示。
