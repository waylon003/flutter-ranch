# Moxton Ranch V2.0 开发总档与分阶段开发计划（Rev 2.1）

> **版本状态**：Rev 2.1（已对齐本地仓库 `docs/v2_domain_mapping.md` 及 Codex 复审提出的 4 项纠偏；配套 `docs/v2_execution_backlog.md` 与 `docs/v2_finance_template_spec.md`）
> **适用项目**：`moxton-ranch-rebuild`（Go 后端 + PostgreSQL UUID + Web 管理端 + Flutter 离线优先 App）
> **目标市场**：澳大利亚 / 新西兰粗放式农牧场（兼容纯畜牧与农牧混合经营）
> **权限基线**：方案 C 正交版（按模块独立授权：**操作等级 `level` + 数据范围 `scope` + 财务敏感开关 `sensitive`** + V1 四角色一键预设）
> **财务参考模型**：基于真实澳洲大型商业牧场预算表 `Budget Model - Lal Lal V2.xlsx` 抽象

---

## 1. V2.0 建设目标与范围边界

### 1.1 核心定位

V1 已在软件仿真与本地/线上联调阶段跑通多牧场 UUID 强隔离、邀请码机制（`ranch_members`）、Google OAuth、Google Maps 草场圈地（`zones`）、畜群与个体台账（`flocks` / `sheep`）、OSS 私有桶及测毛仪仿真器离线同步与弱网恢复链路（注：依据 `docs/15-全项目业务完整性审查与分阶段开发计划.md`，真实双实体手机、蜂窝弱网及真机/量产硬件集中验收仍列为待完成项，数羊仪与 RFID 按独立固件验收表开放）。V2.0 的目标是把系统从「智能硬件数据采集工具」升级为牧场日常可落地的**资产 + 任务 + 财务经营闭环平台**：

* **资产做底座（复用 V1，零平行台账）**：直接扩展 V1 已有 `zones`（草场）与 `flocks` / `sheep`（畜群与个体），新增固定资产/机械/设施台账（`fixed_assets`）与畜群异动流水（`livestock_movements`）；一期 IoT 设备（`devices`）继续统一索引，数羊仪（`ai_camera`）保持**只读观测**，经人工确认盘点后再生成审计调整记录。
* **任务跑现场**：把剪毛、驱虫、疫苗、打药、施肥、机械与围栏维保变成可离线执行的现场工单（`farm_tasks`），完工时顺手带出耗材/外包费用（`task_cost_items`）与收据凭证。
* **财务做归集与偏差监控**：支持每个牧场按自身业务线与科目结构配置财年预算（固定额 + 灵活驱动因子 `JSONB`），自动承接任务和买卖畜群产生的实际流水，实时产出月度 **Budget vs Actual（预算执行对比）** 与 **经营收支与现金报告（Operating Income/Expense & Cash Report）**。

### 1.2 明确范围边界（In Scope vs Decoupled vs V2.1+）

| 维度 | V2.0 核心上线范围（Core） | 解耦按需接入（P2，不阻塞核心上线） | 明确延后（V2.1 / V3） |
| :--- | :--- | :--- | :--- |
| **硬件接入** | 复用 V1 设备在牧场内的业务关联与检测操作；设备技术身份、绑定、转移、解绑与技术生命周期严格归属 `Ling Next`；数羊仪仅作只读观测 | — | **分栏器不纳入 V2.0 / V2.1 排期**（待硬件成熟后另行立项） |
| **权限体系** | 升级为「模块操作等级 `level` + 任务范围 `scope` + 财务敏感开关 `sensitive` + V1 四角色一键预设」，兼容现有邀请码 | — | 多牧场集团级自定义角色、按单条业务线/草场的行级隔离（ABAC） |
| **资产管理** | 扩展 `zones`（静态属性，`PER_HA_INPUT` 首版手工录月度面积）、`flocks`，新建 `fixed_assets` 与 `livestock_movements` | — | 按财年记录同草场多用途轮作与产量的 `zone_season_plans`；固定资产自动会计折旧排期表 |
| **任务中心** | 畜牧/草场/维保三类任务、Flutter 离线执行与 OSS 照片补传、完工转待审财务流水 | 天气敏感任务的 7 天降雨预警联动 | 周期性自动循环排班引擎、复杂多级审批流 |
| **财务模块** | 自定义业务线与科目树（预置 `Lal Lal V2` 澳洲模板）、月度预算（`FIXED` + `driver_type`/`driver_params jsonb`）、实际流水审核、月度 **经营收支与现金报告 + Budget vs Actual** | **Xero 风格 CSV 导出**（按需开启） | **完整 P&L 净利润报表**（需先完备 `Stock Return` 存货台账与 `MII` 生物资产估值）、自产饲草内部转拨（`Fed Out`）、Overhead 按 DSE/HA 自动分摊 |
| **外部数据** | 核心版本不强依赖外部 API | 免费 **MLA Statistics API**（澳洲牛羊参考价）+ **Google Maps Platform Weather API**（按牧场坐标定时缓存） | 付费 AWEX 羊毛拍卖价 API（暂保留手工录入/外部链接） |

---

## 2. 权限体系升级设计（方案 C 正交版：`level + scope + sensitive`）

澳新牧场普遍人少且「一人身兼多职」（合伙人既下地干活又管账、农场经理管全场运营但不看老板薪资与总净利、投资人/顾问能看敏感全盘但只读、外聘会计只审财务不动牧场台账、临时剪毛外包工只看指派给自己的任务）。V2.0 采用**完全正交的按模块独立授权**，将**操作等级 `level`**、**任务数据范围 `scope`** 与**财务敏感数据可见性 `sensitive`** 彻底拆离，消除线性档位之间的互斥漏洞。

### 2.1 数据库增量改造（PostgreSQL 零破坏兼容 V1）

在现有 `ranch_members` 表仅新增 1 列（`000013_v2_foundation.sql`）：

```sql
ALTER TABLE ranch_members
  ADD COLUMN module_perms jsonb NULL,
  ADD CONSTRAINT ranch_members_module_perms_valid
    CHECK (module_perms IS NULL OR ranch_module_perms_valid(module_perms));
```

存储结构示例（农场经理：运营全权，财务可审核流水与管直接成本，但严格屏蔽薪资与资产原值）：

```json
{
  "iot":     { "level": "admin" },
  "asset":   { "level": "admin" },
  "task":    { "level": "admin", "scope": "all" },
  "finance": { "level": "operate", "sensitive": false }
}
```

### 2.2 四大模块正交权限定义

| 模块键 | `level` 严格偏序（可做 `>=` 判定） | 正交扩展维度 | 权限边界说明 |
| :--- | :--- | :--- | :--- |
| **`iot`** | `none` < `read` < `operate` < `admin` | — | **服从 `Ling Next` 边界**：`read` 看检测报告；`operate` 允许批次、测毛/数羊仪检测上传；`admin` 仅管理设备在**牧场内的业务关联**（别名、关联分区/草场与用途上下文）。设备技术身份、绑定、转移、解绑与技术生命周期归 `Ling Next`，不纳入牧场端 `iot` 权限体系（V1 存量 `POST/DELETE /devices` 仅作过渡兼容，后续收口至 `Ling Next` 公开契约） |
| **`asset`** | `none` < `read` < `operate` < `admin` | — | `read` 看草场/固定资产/畜群；`operate` 允许一线工人机械报修、登记畜群出生/死亡/盘点异动；`admin` 允许增删改草场、固定资产与畜群台账 |
| **`task`** | `none` < `read` < `operate` < `admin` | `scope`: **`all` \| `assigned_only`** | `level` 控制动作（`read` 仅查看、`operate` 可打卡完工与填耗材、`admin` 可建/派/改/取消）；`scope` 控制可见与可操作记录集（`assigned_only` 强制限定 `assignee_user_id = 当前用户`） |
| **`finance`** | `none` < `read` < `operate` < `admin` | `sensitive`: **`false` \| `true`** | `level` 严格控制读写管理能力（`read` 仅查询、`operate` 可审核流水/录直接收支/维护非敏感预算、`admin` 可配模板/科目树/全量预算/导出）；`sensitive` 独立控制是否可见 `LABOUR` 薪资科目、固定资产 `purchase_cost` 及全盘经营净汇总（两者互不包含，彻底杜绝“只读看敏感”穿透写接口） |

### 2.3 V1 四角色一键预设映射（兜底与快捷配置）

当 `module_perms IS NULL` 或成员通过 V1 邀请码（`upper(left(ranch_members.id::text, 8))`）加入时，后端自动按以下预设解析；Web 成员编辑页选完预设角色后自动填充对应选项，支持按需微调：

| V1 预设角色 | `iot` | `asset` | `task` | `finance` | 说明 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`owner`** | `admin` | `admin` | `admin` / `all` | `admin` / `sensitive=true` | 代码硬编码强制全权不可降级；唯一拥有修改/删除牧场权限 |
| **`admin`**（农场经理默认） | `admin` | `admin` | `admin` / `all` | `operate` / `sensitive=false` | 默认屏蔽 `LABOUR` 薪资与资产原值，老板可按需开启 `sensitive=true` 或升至 `admin` |
| **`operator`**（牧场工人默认） | `operate` | `operate` | `operate` / `assigned_only` | `none` / `sensitive=false` | 现场执行、设备上传与异常上报，仅看指派给自己的任务，不触碰财务 |
| **`viewer`**（只读默认） | `read` | `read` | `read` / `all` | `none` / `sensitive=false` | 默认仅看运营数据；调 `finance={read, sensitive:true}` 为投资人/顾问，调 `finance={admin, sensitive:true}` 为外聘会计 |

### 2.4 典型澳新岗位配置示例

* **下地干活 + 兼管账的家庭合伙人**：选 `operator` 预设，将 `finance` 改为 `{level:"admin", sensitive:true}`。
* **外部会计师 / Bookkeeper**：选 `viewer` 预设，将 `iot=none`、`task=none`、`asset=read`、`finance={level:"admin", sensitive:true}`。
* **外部顾问 / 投资人（看全盘但不改账）**：选 `viewer` 预设，将 `finance={level:"read", sensitive:true}`。
* **剪毛队 / 修围栏临时外包工**：选 `operator` 预设，将 `iot=none`、`asset=none`、`task={level:"operate", scope:"assigned_only"}`、`finance={level:"none", sensitive:false}`。

### 2.5 Go 鉴权中间件最小侵入改造要点（对齐真实 `platform/http.go`）

> 仓库真实路由统一使用路径参数 `/ranches/:ranchId/...`（而非 `X-Ranch-Id` 请求头），鉴权、事务与跨牧场校验均集中在 `backend/internal/platform/http.go` 的 `App.Handle`。

1. **新增纯逻辑包文件 `backend/internal/platform/perms.go`**：定义 `ModulePerms`、`TaskPerm{Level, Scope}`、`FinancePerm{Level, Sensitive}`、`PermReq{Module, MinLevel, RequireSensitive}`、`DefaultPermsForRole(role)`、`ResolvePerms(role, rawJSON)`、`Allows(req)` 及 `CanSeeFinanceSensitive()`。
2. **扩展 `platform.Request` 与 `Require`**：`Request` 新增 `Perms ModulePerms`；查询 `ranch_members` 时一并读取 `role, module_perms` 并解析落入 `r.Perms`（`owner` 强制全权且 `sensitive=true`）。
3. **保留 `App.Handle`，新增 `App.HandlePerm`**：现有 V1 路由继续走 `App.Handle` 保持 100% 兼容；所有 V2 路由使用 `App.HandlePerm(operation, status, PermReq{...}, fn)`，复用同一套 `pg_advisory_xact_lock`、`pathResources` 与 OpenAPI 契约校验主干。
4. **扩展 `pathResources` 与 `NormalizeReferences`**：将 V2 路径参数（`enterpriseId`、`assetId`、`taskId`、`planId`、`txId`、`accountId`）与请求体 UUID 字段纳入统一跨牧场归属校验与小写规范化。
5. **服务端硬守卫（绝不依赖前端隐藏）**：
   * `task` 列表/详情/完工接口检测 `r.Perms.Task.Scope == "assigned_only"` 时，强制限定 `assignee_user_id = r.Identity.UserID`。
   * `finance` 科目/预算/流水/报表接口检测 `!r.Perms.CanSeeFinanceSensitive()` 时，SQL 强制附加 `AND a.section <> 'LABOUR'`，禁止对 `LABOUR` 科目写预算或流水，且经营报表省略全盘汇总净收支行。
   * `fixed_assets` 序列化检测 `!r.Perms.CanSeeFinanceSensitive()` 时，后端直接置空/省略 `purchase_cost`。

---

## 3. 核心业务闭环与数据流

### 3.1 资产 -> 任务 -> 财务 端到端闭环

1. **预算与台账准备（Web）**：老板/管理员建立业务线（`enterprises`）、套用 `Lal Lal V2` 澳洲标准科目模板、补全 `zones` 面积与 `flocks` 业务线归属、录入固定资产台账并制定财年预算（`budget_plans` + `budget_lines`）。
2. **任务派发与现场执行（Web / App）**：管理者基于农事与维保计划派发 `farm_tasks`；工人在无网草场使用 Flutter 离线打卡完工、填写实际量与耗材外包明细（`task_cost_items`）、拍现场照或收据照；恢复网络后凭 `client_uuid` 幂等提交，照片异步直传 OSS 私有桶并回填 Key。
3. **数羊仪只读观测 -> 人工盘点确认**：`ai_camera` 产生的 `devices.camera_sessions` 严格作为观测记录展示；管理员在 Web/App 核对视频与计数后，显式点击“确认盘点调整”，生成一条带 `source_ref_type='CAMERA_SESSION'` 的 `livestock_movements`（`event_type='COUNT_ADJUST'`）并在同事务增量修正 `flocks.quantity`。
4. **自动转财务待审（Go Workflow）**：任务完工含费用明细时，同事务生成 `status = 'PENDING_REVIEW'` 的 `finance_transactions`；畜群买卖异动（`PURCHASE`/`SALE`）同事务更新 `flocks.quantity` 并生成收支流水。
5. **审核入账与偏差监控（Web）**：财务人员核对收据照片后一键确认（`CONFIRMED`），月度 **Budget vs Actual** 与 **经营收支/现金报告** 实时刷新。

---

## 4. 数据库架构设计（5 张 V1 表扩展 + 11 张 V2 新表）

> 完整字段与 V1 现状逐项对照见 `docs/v2_domain_mapping.md`。

### 4.1 PostgreSQL 统一建表规范（严格对齐 V1 迁移 `000001`–`000012`）

* **主键与租户键**：业务表统一 `id uuid PRIMARY KEY DEFAULT gen_random_uuid()`，牧场级表统一 `ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT` + `UNIQUE (ranch_id, id)`。
* **防跨牧场复合外键**：所有牧场内跨表外键一律使用复合外键 `FOREIGN KEY (ranch_id, <fk_id>) REFERENCES <table>(ranch_id, id) ON DELETE RESTRICT`。
* **离线幂等键**：支持 Flutter 离线创建的表统一包含 `client_uuid uuid NULL`，并建部分唯一索引 `UNIQUE (ranch_id, client_uuid) WHERE client_uuid IS NOT NULL`。
* **数值精度**：金额统一 `numeric(14,2)`，单价/数量/面积统一 `numeric(12,4)`，禁止浮点类型。
* **附件与生命周期**：照片/收据统一存 OSS 私有桶 Object Key 数组（`jsonb NOT NULL DEFAULT '[]'::jsonb`），由后端按权限签发短时下载 URL；尊重 V1 各表既有删除语义，V2 可编辑单据表按业务采用 `deleted_at timestamptz` 或状态机（`VOID`/`ARCHIVED`）。

### 4.2 直接扩展现有 V1 表（5 张，不建平行表）

| 现有 V1 表 | 增量扩展字段 / 说明 |
| :--- | :--- |
| **`ranches`** | 新增 `default_currency varchar(8) NOT NULL DEFAULT 'AUD'`、`fiscal_year_start_month smallint NOT NULL DEFAULT 7 CHECK (fiscal_year_start_month BETWEEN 1 AND 12)`。已有 `longitude`/`latitude` 直接复用于天气缓存。 |
| **`ranch_members`** | 新增 `module_perms jsonb NULL`（含结构校验 `CHECK`）。保留现有 `role`、`status`、`invitation_digest` 与 8 位邀请码派生逻辑。 |
| **`zones`**（替代 `paddocks`） | 新增 `area_ha numeric(12,4) NULL CHECK (area_ha >= 0)`、`land_use varchar(24) NOT NULL DEFAULT 'PASTURE'`（`PASTURE/CROP/FODDER/YARD/OTHER`）、`enterprise_id uuid NULL`（复合 FK 指向 `enterprises`）、`extra_json jsonb NOT NULL DEFAULT '{}'::jsonb`。保留 `boundary_geojson` 校验函数与 `version` 乐观锁。**范围界定**：`zones` 仅存草场当前静态属性，V2.0 首版 `PER_HA_INPUT` 驱动明确只接受人工录入月度面积（可参考 `area_ha`，不强绑年度轮作表）；按财年记录同草场轮作/播种面积/产量的 `zone_season_plans` 划归 V2.1。 |
| **`flocks`**（替代 `livestock_mobs`） | 新增 `enterprise_id uuid NULL`（复合 FK 指向 `enterprises`）、`species varchar(16) NOT NULL DEFAULT 'SHEEP'`（`SHEEP/CATTLE/OTHER`）、`livestock_class varchar(40) NOT NULL DEFAULT ''`（如 `Ewes/Wethers/Lambs/Cows/Heifers/Bulls`）、`dse_per_head numeric(6,2) NULL`、`book_value_per_head numeric(12,2) NULL`。保留已有 `number`/`name`/`breed`/`zone_id`/`quantity`/`health_status`/`status`/`version`，V2 启用异动后 `quantity` 由 `livestock_movements` 事务增量维护。 |
| **`devices`** | **不增业务列**，复用 `product_type`/`zone_id`/`camera_sessions`/`unbound_at`。`ai_camera` 会话仅作只读观测源，不直接写 `flocks.quantity`。 |

### 4.3 公共维度：业务线（1 张新表）

**`enterprises`**（牧场业务线 / 利润中心）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` | `uuid` | `PRIMARY KEY DEFAULT gen_random_uuid()` |
| `ranch_id` | `uuid` | `NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT` |
| `name` | `varchar(80)` | 如 `Merino Breeding`、`Cattle Breeding`、`Barley`、`Fodder`、`Overhead` |
| `category` | `text` | `CHECK (IN ('SHEEP','CATTLE','CROP','FODDER','PASTURE','OVERHEAD'))` |
| `unit_basis` | `text` | `CHECK (IN ('HEAD','DSE','HA','NONE'))` |
| `is_active` | `boolean` | `NOT NULL DEFAULT true` |
| `created_at` / `updated_at` | `timestamptz` | `NOT NULL DEFAULT now()` |

* 约束与索引：`UNIQUE (ranch_id, id)`、`idx_enterprises_ranch (ranch_id, category, is_active)`。

### 4.4 资产模块（2 张新表，与 `zones` / `flocks` / `devices` 协同）

**`fixed_assets`**（牧场自有固定资产、机械与设施）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` / `ranch_id` | `uuid` | PK / 租户 FK，`UNIQUE (ranch_id, id)` |
| `client_uuid` | `uuid` | `NULL`，部分唯一索引 `(ranch_id, client_uuid) WHERE client_uuid IS NOT NULL` |
| `asset_group` | `text` | `CHECK (IN ('BUILDING','VEHICLE','STRUCTURE','PLANT','EQUIPMENT'))` |
| `sub_type` | `varchar(40)` | 如 `Tractor` / `Ute` / `Motorbike` / `Fence` / `Auger` |
| `name` | `varchar(100)` | 如 `Tractor 1 - 155 Massey`、`Ute 2 - Landcruiser` |
| `identifier` | `varchar(64)` | 车牌 / VIN / 资产编号 |
| `zone_id` | `uuid` | `NULL`，复合 FK 指向 `zones(ranch_id, id)` |
| `status` | `text` | `CHECK (IN ('ACTIVE','MAINTENANCE','BROKEN','DISPOSED'))` |
| `purchase_date` | `date` | `NULL` |
| `purchase_cost` | `numeric(14,2)` | `NULL`（**仅 `finance=read_all/full` 可见**） |
| `meter_type` / `meter_reading` | `text` / `numeric(12,2)` | `NONE/KM/HOURS` 与当前读数 |
| `photos` / `extra_json` | `jsonb` | `DEFAULT '[]'` / `DEFAULT '{}'`（Rego/保险到期日、围栏 km、马力等） |
| `version` | `bigint` | `NOT NULL DEFAULT 1`（乐观锁） |
| `deleted_at` / `created_at` / `updated_at` | `timestamptz` | 软删除与审计时间戳 |

* 索引：`idx_fixed_assets_group (ranch_id, asset_group, status) WHERE deleted_at IS NULL`。

**`livestock_movements`**（畜群异动流水表，直接关联 V1 `flocks`）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` / `ranch_id` | `uuid` | PK / 租户 FK，`UNIQUE (ranch_id, id)` |
| `client_uuid` | `uuid` | `NULL`，离线幂等部分唯一索引 |
| `flock_id` | `uuid` | `NOT NULL`，**复合 FK 指向 `flocks(ranch_id, id) ON DELETE RESTRICT`** |
| `event_type` | `text` | `CHECK (IN ('BIRTH','PURCHASE','SALE','DEATH','RECLASS','COUNT_ADJUST'))` |
| `event_date` | `date` | `NOT NULL` |
| `headcount_delta` | `integer` | `NOT NULL`（正数为增，负数为减；事务内同步累加 `flocks.quantity`） |
| `unit_price` / `total_amount` | `numeric(12,2)` / `numeric(14,2)` | `NULL`（买卖填） |
| `source_ref_type` | `text` | `CHECK (IN ('MANUAL','CAMERA_SESSION','FARM_TASK'))` |
| `source_ref_id` | `uuid` | `NULL`（如 `device_id` 或 `task_id`） |
| `source_ref_key` | `varchar(128)` | `NULL`（存 `devices.camera_sessions` 的 session key，确保数羊仪确认可溯源） |
| `notes` | `text` | `NOT NULL DEFAULT ''` |
| `created_by` / `created_at` | `uuid` / `timestamptz` | 操作人与时间（只追加审计日志，冲正用反向记录） |

* 索引：`idx_movements_flock_date (ranch_id, flock_id, event_date)`。

### 4.5 任务模块（2 张新表）

**`farm_tasks`**（农事与维保任务主表）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` / `ranch_id` | `uuid` | PK / 租户 FK，`UNIQUE (ranch_id, id)` |
| `client_uuid` | `uuid` | `NULL`，离线幂等部分唯一索引 |
| `enterprise_id` | `uuid` | `NULL`，复合 FK 指向 `enterprises(ranch_id, id)` |
| `task_category` | `text` | `CHECK (IN ('LIVESTOCK','PADDOCK','MAINTENANCE','GENERAL'))` |
| `activity_code` | `varchar(40)` | `SHEARING/CRUTCHING/DRENCH/VACCINE/JETTING/SPRAYING/FERTILISING/REPAIR` |
| `title` | `varchar(120)` | `NOT NULL` |
| `target_type` / `target_id` | `text` / `uuid` | `CHECK (IN ('ZONE','FLOCK','FIXED_ASSET','DEVICE','NONE'))`（严格对齐 V1 实体名） |
| `assignee_user_id` | `uuid` | `NULL REFERENCES users(id) ON DELETE SET NULL` |
| `planned_date` / `completed_at` | `date` / `timestamptz` | 计划执行日 / 完工时间 |
| `status` | `text` | `CHECK (IN ('TODO','IN_PROGRESS','DONE','CANCELLED'))` |
| `planned_qty` / `actual_qty` / `qty_unit` | `numeric(12,2)` / `varchar(16)` | 计划量 / 实际量 / 单位（`HEAD/HA/HOURS/KM/TON`） |
| `weather_sensitive` | `boolean` | `NOT NULL DEFAULT false` |
| `photos` / `notes` | `jsonb` / `text` | OSS Key 列表与现场说明 |
| `version` / `deleted_at` | `bigint` / `timestamptz` | 乐观锁与软删除 |

* 索引：`idx_tasks_ranch_status_date (ranch_id, status, planned_date)`、`idx_tasks_assignee (ranch_id, assignee_user_id, status)`、`idx_tasks_target (ranch_id, target_type, target_id)`。

**`task_cost_items`**（任务耗材与外包费用明细）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` / `ranch_id` | `uuid` | PK / 租户 FK，`UNIQUE (ranch_id, id)` |
| `task_id` | `uuid` | `NOT NULL`，复合 FK 指向 `farm_tasks(ranch_id, id)` |
| `account_id` | `uuid` | `NULL`，复合 FK 指向 `finance_accounts(ranch_id, id)` |
| `item_name` | `varchar(100)` | 如 `PLATINUM Drench`、`Urea`、`Landcruiser 轮胎` |
| `quantity` / `unit` / `unit_cost` | `numeric(12,4)` / `varchar(16)` | 实际用量、单位与单价 |
| `total_cost` | `numeric(14,2)` | 小计 |
| `synced_tx_id` | `uuid` | `NULL`（已转财务流水 ID，防重） |

* 索引：`idx_task_costs_task (ranch_id, task_id)`。

### 4.6 财务模块（4 张新表）

**`finance_accounts`**（自定义会计科目树）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` / `ranch_id` | `uuid` | PK / 租户 FK，`UNIQUE (ranch_id, id)` |
| `parent_id` | `uuid` | `NULL`，复合 FK 指向 `finance_accounts(ranch_id, id)` |
| `account_code` | `varchar(24)` | 兼容 Xero/MYOB 编码（如 `41010`、`51020`、`61010`） |
| `name` | `varchar(100)` | 科目名称 |
| `section` | `text` | `CHECK (IN ('INCOME','DIRECT_COST','LABOUR','OVERHEAD'))` |
| `default_is_cash` | `boolean` | `NOT NULL DEFAULT true` |
| `sort_order` / `is_active` | `integer` / `boolean` | 展示顺序与启停状态 |

* 约束与索引：`UNIQUE (ranch_id, account_code)`、`idx_accounts_section (ranch_id, section, sort_order)`。

**`budget_plans`**（财年预算方案主表）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` / `ranch_id` | `uuid` | PK / 租户 FK，`UNIQUE (ranch_id, id)` |
| `name` | `varchar(100)` | 如 `FY2025/26 基准预算` |
| `fiscal_year_start` / `fiscal_year_end` | `date` | 澳洲默认 7 月 1 日 – 次年 6 月 30 日 |
| `currency` | `varchar(8)` | `NOT NULL DEFAULT 'AUD'` |
| `status` | `text` | `CHECK (IN ('DRAFT','ACTIVE','ARCHIVED'))` |

* 索引：`idx_budget_plans_ranch (ranch_id, fiscal_year_start, status)`。

**`budget_lines`**（月度预算明细行 — 灵活驱动因子版）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` / `ranch_id` | `uuid` | PK / 租户 FK，`UNIQUE (ranch_id, id)` |
| `plan_id` / `enterprise_id` / `account_id` | `uuid` | 均为 `NOT NULL` 复合 FK |
| `month_date` | `date` | 统一存当月 1 号（如 `2025-10-01`） |
| `calc_mode` | `text` | `CHECK (IN ('FIXED','DRIVER'))` |
| `driver_type` | `text` | `NULL`（`DRIVER` 时必填）：`PER_HEAD_TREATMENT`（头数×次数×比例×单价）/ `PER_HA_INPUT`（面积×单公顷用量×单价 + 运费 + 撒施费）/ `LABOUR_HOURS`（工时×时薪×(1+Super)）/ `PERCENT_OF_BASE` |
| `driver_params` | `jsonb` | `NOT NULL DEFAULT '{}'::jsonb`，按 `driver_type` 存可解释结构化参数（如 `{"headcount":3200,"times":2,"ratio":0.85,"unit_price":1.45}`） |
| `budget_amount` | `numeric(14,2)` | 服务端按 `driver_type` + `driver_params` 重算后落库的月度预算额 |
| `is_cash` | `boolean` | `NOT NULL DEFAULT true` |
| `notes` | `varchar(255)` | 假设备注 |

* 索引：`idx_budget_lines_agg (ranch_id, plan_id, month_date, enterprise_id, account_id)`。

**`finance_transactions`**（实际经营收支与现金流水表）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` / `ranch_id` | `uuid` | PK / 租户 FK，`UNIQUE (ranch_id, id)` |
| `client_uuid` | `uuid` | `NULL`，离线幂等部分唯一索引 |
| `tx_date` | `date` | `NOT NULL` |
| `enterprise_id` / `account_id` | `uuid` | `NOT NULL` 复合 FK |
| `direction` | `text` | `CHECK (IN ('IN','OUT'))` |
| `quantity` / `unit` / `unit_price` | `numeric(12,4)` / `varchar(16)` | 可选，用于算单头/单公顷实际成本 |
| `amount` | `numeric(14,2)` | `NOT NULL` |
| `is_cash` | `boolean` | `NOT NULL DEFAULT true` |
| `status` | `text` | `CHECK (IN ('PENDING_REVIEW','CONFIRMED','VOID'))` |
| `source_type` / `source_id` | `text` / `uuid` | `MANUAL/FARM_TASK/LIVESTOCK_MOVEMENT/CSV_IMPORT` |
| `asset_type` / `asset_id` | `text` / `uuid` | 可选关联资产（`ZONE/FLOCK/FIXED_ASSET/DEVICE`） |
| `counterparty` / `invoice_no` | `varchar(100)` / `varchar(64)` | 供应商或买家 / 发票号 |
| `receipt_photos` | `jsonb` | `NOT NULL DEFAULT '[]'::jsonb` |
| `created_by` / `reviewed_by` | `uuid` | 制单人 / 审核人（FK 指向 `users(id)`） |
| `deleted_at` | `timestamptz` | `NULL`（软删除） |

* 索引：`idx_tx_bva (ranch_id, status, tx_date, enterprise_id, account_id)`、`idx_tx_asset (ranch_id, asset_type, asset_id)`。

### 4.7 外部免费数据缓存（2 张新表，归属解耦 P2 阶段）

* **`market_price_snapshots`**：`id uuid PK`、`source varchar(32)`（`MLA`）、`indicator_code varchar(64)`、`species varchar(16)`（`SHEEP/CATTLE`）、`region varchar(64)`、`price_date date`、`price_value numeric(12,4)`、`unit varchar(24)`、`raw_json jsonb`、`fetched_at timestamptz`。唯一索引 `(source, indicator_code, region, price_date)`。
* **`ranch_weather_cache`**：`id uuid PK`、`ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE CASCADE`、`forecast_date date`、`temp_min`/`temp_max numeric(6,2)`、`rain_prob numeric(5,2)`、`rain_mm numeric(8,2)`、`wind_kph numeric(6,2)`、`condition_code varchar(40)`、`fetched_at timestamptz`。唯一索引 `(ranch_id, forecast_date)`。

---

## 5. Go 后端架构与核心接口清单（对齐真实目录与路由风格）

### 5.1 目录结构（沿用 `backend/internal/<module>` 扁平模块化风格）

```text
backend/internal/
├── platform/
│   ├── http.go              # 扩展 Request.Perms、App.HandlePerm、pathResources、NormalizeReferences
│   └── perms.go             # 新增：ModulePerms 解析、V1 四角色预设、CanSeeFinanceSensitive
├── auth_system/
│   └── members.go           # 扩展：返回 effective_perms/module_perms，支持 PATCH 更新 module_perms
├── ranch_zone/              # 扩展：zones 支持 area_ha/land_use/enterprise_id；remove() 空牧场校验补充 V2 表
├── livestock/               # 扩展：flocks 支持 enterprise_id/species/livestock_class/dse/book_value；新增 movements
├── device_wool/             # V1 保持兼容，后续按需迁至 HandlePerm(iot)
├── device_camera/           # V1 保持只读观测，提供会话供盘点确认引用
├── enterprise/              # 新增：业务线 CRUD
├── fixed_asset/             # 新增：固定资产台账、故障报修、purchase_cost 脱敏
├── farm_task/               # 新增：任务 CRUD、assigned_only 过滤、sync-batch 离线幂等同步、完工事务编排
├── finance/                 # 新增：澳洲模板初始化、科目树、预算(FIXED+DRIVER)、流水审核、经营收支与现金 BvA、Xero CSV 导出(P2)
└── external/                # P2 解耦：MLA Statistics API & Google Maps Weather API 客户端与定时缓存
```

### 5.2 V2.0 核心 REST API 清单（统一沿用 `/api/v2/ranches/:ranchId/...`）

| 模块 | 方法与路径 | 说明 | 最低权限要求（`level` / `scope` / `sensitive`） |
| :--- | :--- | :--- | :--- |
| **权限** | `PATCH /api/v1/ranches/:ranchId/members/:memberId` | 复用现有成员更新接口，支持更新 `module_perms`（`owner` 不可降级） | `p.Maintain` + `canManageMember` |
| **业务线** | `GET/POST/PATCH /api/v2/ranches/:ranchId/enterprises` | 牧场业务线管理 | 读：牧场活跃成员；写：`asset:admin` 或 `finance:admin` |
| **资产** | `GET/POST/PATCH/DELETE /api/v2/ranches/:ranchId/fixed-assets` | 固定资产台账（`!CanSeeFinanceSensitive()` 脱敏 `purchase_cost`） | 读：`asset:read`；写：`asset:admin` |
| **资产** | `POST /api/v2/ranches/:ranchId/fixed-assets/:assetId/report-issue` | 现场快速报修（改状态并可选建维保任务） | `asset:operate` |
| **资产** | `GET/POST /api/v2/ranches/:ranchId/flocks/:flockId/movements` | 查询/登记畜群异动（出生/死亡/买卖/人工确认数羊仪 `COUNT_ADJUST`，幂等） | 读：`asset:read`；写：`asset:operate`（买卖联动财务） |
| **任务** | `GET/POST/PATCH /api/v2/ranches/:ranchId/tasks` | 任务列表与管理（`scope=assigned_only` 自动按当前用户过滤） | 读：`task:read`；建/派/改：`task:admin` |
| **任务** | `POST /api/v2/ranches/:ranchId/tasks/sync-batch` | Flutter 离线任务、耗材与照片 Key 批量幂等同步 | `task:operate`（`assigned_only` 仅限本人任务） |
| **任务** | `POST /api/v2/ranches/:ranchId/tasks/:taskId/complete` | 任务完工并可选同事务生成待审财务流水 | `task:operate`（`assigned_only` 限本人）或 `task:admin` |
| **财务** | `POST /api/v2/ranches/:ranchId/finance/templates/apply` | 一键初始化澳洲标准模板（基于 `Lal Lal V2` 业务线与科目码） | `finance:admin` |
| **财务** | `GET/POST/PATCH /api/v2/ranches/:ranchId/finance/accounts` | 科目树管理（`sensitive=false` 服务端强制过滤 `LABOUR`） | 读：`finance:read`；写：`finance:admin` |
| **财务** | `GET/POST/PATCH /api/v2/ranches/:ranchId/finance/budget-plans` | 财年预算方案管理 | 读：`finance:read`；写：`finance:operate`（非敏感）/ `finance:admin` |
| **财务** | `PUT /api/v2/ranches/:ranchId/finance/budget-plans/:planId/lines:batch` | 批量保存/按 `driver_type` 重算月度预算行（写 `LABOUR` 科目需 `sensitive=true`） | `finance:operate`（写 `LABOUR` 须 `sensitive=true`） |
| **财务** | `GET/POST /api/v2/ranches/:ranchId/finance/transactions` | 实际流水查询与手工录入（`client_uuid` 幂等） | 读：`finance:read`；写：`finance:operate`（写 `LABOUR` 须 `sensitive=true`） |
| **财务** | `POST /api/v2/ranches/:ranchId/finance/transactions/:txId/review` | 审核确认（`CONFIRMED`）或作废（`VOID`）待审流水 | `finance:operate` |
| **财务** | `GET /api/v2/ranches/:ranchId/finance/reports/operating-bva` | 月度 **经营收支与现金报告 + Budget vs Actual**（支持 `cash_only=true/false`、`enterprise_id` 筛选） | `finance:read`（`sensitive=false` 过滤 `LABOUR` 与汇总净收支） |
| **P2 解耦** | `GET /api/v2/ranches/:ranchId/finance/export/xero-csv` | 按 Xero 科目编码导出标准对账 CSV（按需阶段） | `finance:admin` + `sensitive=true` |
| **P2 解耦** | `GET /api/v2/ranches/:ranchId/dashboard/v2-summary` | 扩展驾驶舱（7 天天气 + MLA 参考价 + 待办 + 本月预算进度） | 牧场活跃成员（按各自 `module_perms` 裁剪卡片） |

---

## 6. Web 管理端与 Flutter App 分工矩阵

遵循「复杂配置与报表归 Web，现场轻量录入与离线同步归 App」原则：

| 功能模块 | Web 管理端（`ranchadmin.moxton.ai`） | Flutter 移动端 App |
| :--- | :--- | :--- |
| **权限与设置** | 成员管理、四角色一键预设与 4 模块 `level`/`scope` 微调、业务线配置 | 只读拉取当前牧场的 `effective_perms` 控制功能显隐 |
| **资产模块** | `zones` 面积与用途维护、固定资产全量台账、`flocks` 台账与异动审计、数羊仪观测记录人工确认盘点 | 扫码/搜索查机械与畜群、一键故障报修（离线拍照）、畜群异动登记、现场查看数羊仪观测并提交盘点确认 |
| **任务模块** | 日历/看板派单、按草场/畜群/机械发起任务、完工复核 | **核心主战场**：离线待办清单（按 `scope` 过滤）、打卡完工、录入实际量与耗材、OSS 照片队列补传 |
| **财务模块** | 模板初始化、科目树管理、年度预算表编制（`FIXED`/`DRIVER`）、待审流水审核工作台、经营收支与现金 BvA 看板 | 轻量「记一笔收支/拍发票」与本月预算进度卡片（按 `finance.level` 显隐） |
| **外部数据（P2）** | 看板展示 MLA 牛羊价格趋势 + 天气预报 | 首页天气卡片 + 天气敏感任务降雨提示 |

---

## 7. 分阶段开发计划（逐阶段任务包详见 `docs/v2_execution_backlog.md`）

去掉拍脑袋固定周数排期，按依赖顺序拆为 **5 个核心里程碑（M0–M4）** 与 **1 个解耦按需阶段（P2）**，详细迁移清单、API 契约、负向测试与失败处理见 `docs/v2_execution_backlog.md`：

* **M0（底座升级、正交权限拆分与业务线）**：落地 `000013_v2_foundation.sql`、`platform/perms.go`、`App.HandlePerm` 与 `enterprises`；必测财务两类反向用例（`read+sensitive:true` 禁止写、`operate+sensitive:false` 禁止看 `LABOUR`）及 `task` 正交越权拦截。
* **M1（资产模块落地）**：扩展 `zones`/`flocks`，新建 `fixed_assets`/`livestock_movements`；必测数羊仪盘点确认并发防重（部分唯一索引）、负存栏保护、异动审计不可变与 `purchase_cost` 服务端硬脱敏。
* **M2（任务中心与离线同步）**：新建 `farm_tasks`/`task_cost_items` 与 `sync-batch`；必测目标对象与指派成员的牧场归属校验、移除成员边界及 `assigned_only` 严格隔离。
* **M3（财务核心、澳洲模板与经营收支 BvA）**：**强前置依赖 `docs/v2_finance_template_spec.md` 经 Codex 复核 `Lal Lal V2.xlsx` 定稿**；必测 `Lal Lal V2` 真实样例回算误差 `0.00` 与财务正交权限全矩阵回归。
* **M4（联调验收、生产迁移演练与正式放量）**：严格区分**本地验收**、**生产迁移演练（staging/快照预演与回滚）**与**正式放量条件**（软件上线与真机/量产硬件集中验收解耦）。
* **P2（解耦按需阶段）**：按需接入 **MLA Statistics API**（商业展示前向 `insights@mla.com.au` 确认书面许可）、**Google Maps Platform Weather API**（定时刷新 `ranch_weather_cache`）与 **Xero CSV 对账导出**。

---

## 8. 关键技术风险与规避措施

1. **离线同步时间差导致的存栏/状态覆盖**：畜群头数一律通过 `livestock_movements.headcount_delta` 在事务内增量更新 `flocks.quantity`，严禁移动端直接覆盖绝对头数；数羊仪 `camera_sessions` 仅作只读观测，须人工确认后生成 `COUNT_ADJUST`（并受并发唯一索引防重保护）。
2. **不同牧场财年起始月不同**：所有预算汇总与 BvA 报表按 `budget_plans.fiscal_year_start` 动态展开 12 个月，不写死自然年（1–12 月），天然兼容澳洲 7 月–次年 6 月财年与新西兰 6 月/7 月财年。
3. **财务口径与权限泄露风险**：V2.0 严格区分「经营收支与现金报告」与 V2.1「含 Stock Return / MII 的完整 P&L」；`finance.level` 与 `finance.sensitive` 正交判定，`LABOUR` 过滤和 `fixed_assets.purchase_cost` 脱敏全部在 Go 服务端 SQL/序列化层强制执行。
4. **V2.1 平滑演进预留**：V2.0 已在 `flocks` 预留 `dse_per_head` / `book_value_per_head`，在 `livestock_movements` 完整沉淀 6 类异动事件，在 `finance_transactions` 预留 `is_cash`，在 `enterprises` 预留 `unit_basis`，后续上线 V2.1 的 `zone_season_plans`、月度 `Stock Return`、`MII` 存货变动、自产饲草 `Fed Out` 内部转拨与 Overhead 分摊时无需重构主表。
