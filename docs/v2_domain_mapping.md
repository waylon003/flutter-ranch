# V1 现状与 V2 数据映射表（`moxton-Ranch-rebuild`）

> **文档性质**：V1 结构基线与 V2 领域映射。当前结构基线对应 PostgreSQL 迁移 `000001`–`000012`，另在 M0 实现后新增 `000013_v2_foundation.sql` 与 `platform.HandlePerm`。
> **对照基准**：`docs/moxton_ranch_v2_master_plan.md`（Rev 2.1）、`docs/v2_execution_backlog.md`、`docs/Budget Model - Lal Lal V2.xlsx` 财务抽象模型。
> **范围约定**：保留 V1 基线事实和后续模块设计。权限结构与 M0 已实现范围以 V2.1、M0 任务包和当前代码为准。

---

## 0. Rev 1 盲设计假设与 V1 基线的差异

在正式进入表映射前，先对齐盲设计阶段（`moxton_ranch_v2_master_plan.md` Rev 1）与真实仓库的 6 处结构性差异，避免后续建表和写中间件时返工：

| 维度 | V2 总档（Rev 1）假设 | 仓库真实实现 | V2 统一落地决策 |
| :--- | :--- | :--- | :--- |
| **主键与租户键类型** | `BIGINT` 自增主键 + `ranch_id BIGINT` | **PostgreSQL `uuid PRIMARY KEY DEFAULT gen_random_uuid()`** + `ranch_id uuid` + 复合 `UNIQUE (ranch_id, id)` + 复合外键 | **全部新表严格沿用 `uuid` 主键、`ranch_id uuid` 与复合外键** |
| **草场与畜群表** | 引用 `paddocks`、新建 `livestock_mobs` | 已存在 **`zones`**（草场）与 **`flocks` / `sheep`**（畜群与个体） | **直接扩展 `zones` 与 `flocks`**，取消新建 `livestock_mobs`（V2 新表由 12 张精简为 **11 张**） |
| **删除与生命周期约定** | 假设统一使用 `deleted_at` | 各表按业务语义分化：`zones`/`ranch_members` 硬删、`flocks` 用 `status`、`devices` 用 `unbound_at`、`wool_*` 不可变、`users` 用 `deleted_at` | 沿用现有各表删除语义；V2 业务单据表（`fixed_assets`/`farm_tasks`/`finance_transactions`）按需使用 `deleted_at` 或 `status='VOID'` |
| **鉴权与租户路由** | `middleware/ranch_scope.go` + 请求头 `X-Ranch-Id` | **路由路径参数 `/ranches/:ranchId/...`**，由 `platform/http.go` 的 `App.Handle` 统一开启事务、`LockRanch`、`Require`、`pathResources` 与 OpenAPI 契约校验 | **不另造 `X-Ranch-Id` 中间件**，直接在 `platform/http.go` 扩展 `Request.Perms` 与 `App.HandlePerm` |
| **权限模型维度** | `task` 线性枚举 `none/assigned_only/read/admin` | V1 仅 4 级线性角色 `owner/admin/operator/viewer`（`p.Read/Maintain/Import/Owner`）；V2 M0 已新增 `module_perms` | 拆分为操作等级 `level`、任务范围 `scope` 和财务敏感性 `sensitive`，后端拒绝未知权限值 |
| **数羊仪与财务口径** | 数羊仪直改存栏；V2.0 挂 P&L 净利；`DRIVER` 写死 3 列 | 数羊仪数据存于 `devices.camera_sessions jsonb` | 数羊仪仅作**只读观测**，人工确认后生成 `COUNT_ADJUST`；V2.0 财务报表口径为**经营收支与现金报告 + BvA**（Stock Return 完备后再开放完整 P&L）；`budget_lines` 改用 `driver_type + driver_params jsonb` |

---

## 1. V1 现状基线（基于 PostgreSQL 迁移 `000001`–`000012` 与 Go 路由代码）

### 1.1 数据库全局约定（实测基线）

* **数据库引擎与扩展**：PostgreSQL，`pgcrypto` 提供 `gen_random_uuid()`。
* **主键约定**：除 `wool_records` 主键为 `record_id uuid`、`device_registry` 主键为 `device_sn varchar(128)` 外，其余业务表均为 `id uuid PRIMARY KEY DEFAULT gen_random_uuid()`。
* **多租户强隔离机制**：
  * 所有牧场级表均包含 `ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT`（仅 `wool_records` 为 `ON DELETE CASCADE`）。
  * 主实体表（`zones`、`flocks`、`sheep`、`devices`、`wool_batches`）均建有 `UNIQUE (ranch_id, id)`，跨表关联全部采用**复合外键** `FOREIGN KEY (ranch_id, <fk_id>) REFERENCES <table>(ranch_id, id) ON DELETE RESTRICT`，从数据库层杜绝跨牧场引用。
  * 应用层在 `platform/http.go` 的 `App.Handle` 中每次写/读牧场请求都会执行 `LockRanch`（`pg_advisory_xact_lock(hashtextextended('ranch:' || ranchId, 0))`）与 `pathResources(r)` 校验路径中所有资源 UUID 归属当前 `ranch_id`。
* **并发控制**：`zones`、`flocks`、`sheep` 均采用 `version bigint NOT NULL DEFAULT 1` 乐观锁。
* **删除与生命周期（无统一 `deleted_at`）**：
  * `users`：`deleted_at timestamptz`（软删/去标识化）。
  * `ranches`：硬删除，但 `ranch_zone/service.go` 的 `remove()` 会先校验 `zones`、`flocks`、`devices`、`sheep`、`wool_batches`、`wool_records` 以及其他 `ranch_members` 全部为空才允许删除。
  * `zones`：硬删除（被 `flocks`/`devices`/`wool_batches` 引用时由 `ON DELETE RESTRICT` 拦截）。
  * `flocks`：状态停用（`status IN ('active', 'inactive')`），无 `deleted_at`。
  * `sheep`：无 `deleted_at` 与 `status`，由 `platform` 中 `VisibleSheepSQL` 统一控制列表与统计可见性。
  * `devices`：软解绑（`unbound_at timestamptz` + `status IN ('active', 'inactive')`，约束 `CHECK (unbound_at IS NULL OR status = 'inactive')`），活跃设备 SN 唯一索引 `devices_active_sn_unique ON devices (upper(device_sn)) WHERE unbound_at IS NULL`。
  * `ranch_members`：移出或重邀过期记录时硬删除；由延迟约束触发器 `ranches_require_active_owner`、`ranch_members_require_active_owner` 及部分唯一索引 `ranch_members_one_active_owner` 强制每个牧场有且仅有 1 名 `active` 的 `owner`。
  * `wool_batches` / `wool_records`：只追加不可变，由触发器 `wool_batches_validate_context`、`wool_records_immutable`、`wool_records_touch_updated_at` 保护。

### 1.2 V1 核心表真实结构清单

#### ① `ranches`（牧场主表，`000001` / `000011` / `000012`）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` | `uuid` | `PRIMARY KEY DEFAULT gen_random_uuid()` |
| `name` | `varchar(120)` | `NOT NULL` |
| `state_code` | `text` | `NULL`（`000012` 改为可空），枚举 `ACT/NSW/NT/QLD/SA/TAS/VIC/WA` |
| `locality` | `varchar(120)` | `NULL`，约束 `CHECK ((state_code IS NULL) = (locality IS NULL))` |
| `address` | `varchar(300)` | `NOT NULL DEFAULT ''` |
| `longitude` / `latitude` | `double precision` | `NULL`（支持 Google Maps 与后续天气坐标缓存） |
| `time_zone` | `varchar(80)` | `NOT NULL DEFAULT 'Australia/Sydney'` |
| `created_at` / `updated_at` | `timestamptz` | `NOT NULL DEFAULT now()` |

#### ② `ranch_members` 与邀请码机制（`000001` / `000005` / `000011`）

> **重要事实**：V1 **没有独立的 `invitations` 表**。邀请记录直接存在 `ranch_members`（`status = 'invited'`），**8 位邀请码**由 `ranch_members.id` 确定性派生：`upper(left(id::text, 8))`，提交时结合 `invitation_digest`（邮箱/目标摘要）和 `invitation_expires_at`（7 天有效期）核验。

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` | `uuid` | `PRIMARY KEY DEFAULT gen_random_uuid()`（前 8 位大写即邀请码） |
| `ranch_id` | `uuid` | `NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT` |
| `user_id` | `uuid` | `NULL`（`000011` 起允许待注册邮箱邀请为 NULL），`REFERENCES users(id) ON DELETE RESTRICT` |
| `role` | `text` | `NOT NULL CHECK (role IN ('owner', 'admin', 'operator', 'viewer'))` |
| `status` | `text` | `NOT NULL CHECK (status IN ('invited', 'active'))` |
| `invitation_digest` | `text` | `NULL`，防重复待处理邀请（部分唯一索引 `ranch_pending_target (invitation_digest, ranch_id) WHERE user_id IS NULL`） |
| `invitation_expires_at` | `timestamptz` | `NULL`，邀请过期时间 |
| `invited_by` | `uuid` | `NULL REFERENCES users(id) ON DELETE SET NULL` |
| `invitation_hint` | `text` | `NULL`（`000011` 新增，脱敏展示邀请目标提示） |
| `created_at` / `updated_at` | `timestamptz` | `NOT NULL DEFAULT now()` |

* **关键约束**：`UNIQUE (ranch_id, user_id)`（非空时生效）；部分唯一索引 `ranch_members_one_active_owner ON ranch_members (ranch_id) WHERE role='owner' AND status='active'`；唯一活跃 Owner 触发器。

#### ③ `zones`（草场/围场表，`000001`）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` | `uuid` | `PRIMARY KEY DEFAULT gen_random_uuid()` |
| `ranch_id` | `uuid` | `NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT` |
| `name` | `varchar(100)` | `NOT NULL` |
| `boundary_geojson` | `jsonb` | `NULL`，由数据库函数 `ranch_boundary_geojson_valid` 与 `ranch_ring_self_intersects` 强制校验合法单环 Polygon（4–1000 点，不可自相交） |
| `version` | `bigint` | `NOT NULL DEFAULT 1`（乐观锁） |
| `created_at` / `updated_at` | `timestamptz` | `NOT NULL DEFAULT now()` |

* **关键约束**：`UNIQUE (ranch_id, id)`。无 `deleted_at`（硬删，被引用时受 `ON DELETE RESTRICT` 保护）。

#### ④ `flocks`（畜群表，`000001` / `000009`）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` | `uuid` | `PRIMARY KEY DEFAULT gen_random_uuid()` |
| `ranch_id` | `uuid` | `NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT` |
| `number` | `varchar(64)` | `NOT NULL`，`UNIQUE (ranch_id, number)` |
| `name` | `varchar(120)` | `NOT NULL` |
| `flock_type` | `varchar(64)` | `NOT NULL DEFAULT ''` |
| `breed` | `varchar(80)` | `NOT NULL DEFAULT ''` |
| `zone_id` | `uuid` | `NULL`，`FOREIGN KEY (ranch_id, zone_id) REFERENCES zones(ranch_id, id) ON DELETE RESTRICT` |
| `quantity` | `bigint` | `NULL CHECK (quantity >= 0)`（`000009` 改为可空） |
| `health_status` | `text` | `NOT NULL DEFAULT 'unknown' CHECK (IN ('unknown','healthy','attention','quarantine'))` |
| `status` | `text` | `NOT NULL DEFAULT 'active' CHECK (IN ('active','inactive'))` |
| `version` | `bigint` | `NOT NULL DEFAULT 1`（乐观锁） |
| `created_at` / `updated_at` | `timestamptz` | `NOT NULL DEFAULT now()` |

* **关键约束**：`UNIQUE (ranch_id, id)`、`UNIQUE (ranch_id, number)`。

#### ⑤ `sheep`（个体羊只表，`000001`）

| 字段 | PostgreSQL 类型 | 约束 / 说明 |
| :--- | :--- | :--- |
| `id` | `uuid` | `PRIMARY KEY DEFAULT gen_random_uuid()` |
| `ranch_id` | `uuid` | `NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT` |
| `animal_id` | `varchar(64)` | `NOT NULL`，耳标/个体号，`UNIQUE (ranch_id, animal_id)` |
| `flock_id` | `uuid` | `NULL`，`FOREIGN KEY (ranch_id, flock_id) REFERENCES flocks(ranch_id, id) ON DELETE RESTRICT` |
| `first_seen_at` / `last_seen_at` | `timestamptz` | `NOT NULL` |
| `version` | `bigint` | `NOT NULL DEFAULT 1` |

* **关键约束**：`UNIQUE (ranch_id, id)`、`UNIQUE (ranch_id, id, animal_id)`；索引 `sheep_current_flock (ranch_id, flock_id)`。

#### ⑥ IoT 设备与检测数据（`devices` / `wool_batches` / `wool_records`，`000001` / `000002` / `000003` / `000004` / `000008` / `000010`）

* **`devices`**：`id uuid PK`、`ranch_id uuid`、`device_sn varchar(128)`、`product_type text CHECK (IN ('wool_analyzer','ai_camera','rfid_printer'))`、`name varchar(100)`、`zone_id uuid NULL`（复合 FK 指向 `zones`）、`status text CHECK (IN ('active','inactive'))`、`camera_sessions jsonb NOT NULL DEFAULT '{}'::jsonb`（仅 `ai_camera` 允许非空，存放数羊仪会话观测结果与视频元数据）、`unbound_at timestamptz NULL`、`created_at`。
* **`wool_batches`**：`id uuid PK`、`ranch_id uuid`、`device_id uuid`（复合 FK 指向 `devices`）、`source_batch_id bigint >= 1`、`name varchar(120)`、`zone_id uuid NULL`、`flock_id uuid NULL`、`created_at`。由触发器 `wool_batches_validate_context` 校验上下文一致性。
* **`wool_records`**：`record_id uuid PK`、`ranch_id uuid`、`device_id uuid`、`batch_id uuid`、`source_batch_id bigint`、`sheep_id uuid`、`animal_id varchar(64)`、`board_record jsonb`、`availability jsonb`、`photos jsonb DEFAULT '[]'`、`received_at timestamptz`、`updated_at timestamptz`（`000010` 新增，用于增量同步索引 `wool_records_incremental_sync (ranch_id, updated_at, received_at, record_id)`）。
* **平台/辅助表**（V2 不改动核心语义）：`users`、`user_identities`、`admin_users`、`admin_audit_logs`、`device_registry`、`feedback_tickets`、`app_releases`、`legal_documents`。

### 1.3 V1 现有核心 REST API 与权限清单（`/api/v1`）

所有牧场接口均挂载在 `auth.Authenticate()` 之后，路径统一以 `/api/v1/ranches/:ranchId` 开头：

| 业务域 | 方法与路径 | V1 角色组 | 对应代码文件 |
| :--- | :--- | :--- | :--- |
| **牧场** | `GET /ranches`、`POST /ranches` | 登录即可 | `internal/ranch_zone/service.go` |
| **牧场** | `GET /ranches/:ranchId`、`GET /ranches/:ranchId/dashboard` | `p.Read` | `internal/ranch_zone/service.go` / `dashboard.go` |
| **牧场** | `PUT /ranches/:ranchId`、`DELETE /ranches/:ranchId` | `p.Owner` | `internal/ranch_zone/service.go` |
| **草场** | `GET /ranches/:ranchId/zones` | `p.Read` | `internal/ranch_zone/service.go` |
| **草场** | `POST /ranches/:ranchId/zones`、`PATCH/DELETE .../zones/:zoneId` | `p.Maintain` | `internal/ranch_zone/service.go` |
| **畜群/个体** | `GET .../flocks`、`GET .../flocks/:flockId`、`GET .../sheep` | `p.Read` | `internal/livestock/service.go` |
| **畜群/个体** | `POST .../flocks`、`PUT .../flocks/:flockId`、`PATCH .../sheep`、`PATCH .../sheep/:sheepId` | `p.Maintain` | `internal/livestock/service.go` |
| **设备/测毛** | `GET .../devices`、`GET .../wool-batches`、`GET .../wool-records`、`GET .../wool-records/:recordId` | `p.Read` | `internal/device_wool/service.go` |
| **设备/测毛** | `POST .../devices`、`PATCH/DELETE .../devices/:deviceId` | `p.Maintain` | `internal/device_wool/service.go` |
| **设备/测毛** | `POST/PATCH .../wool-batches*`、`POST .../wool-records:ingest`、照片签发/完成/下载 | `p.Import` | `internal/device_wool/service.go` |
| **数羊仪** | `GET .../devices/:deviceId/camera-sessions` | `p.Read` | `internal/device_camera/service.go` |
| **数羊仪** | `POST .../devices/:deviceId/camera-sessions`、视频签发/完成/下载 | `p.Import` | `internal/device_camera/service.go` |
| **成员/邀请** | `GET/POST .../members`、`PATCH/DELETE .../members/:memberId` | `p.Maintain` + `canManageMember` | `internal/auth_system/members.go` |
| **成员/邀请** | `GET /me/ranch-invitations`、`POST /me/ranch-invitations/accept-code`、`POST .../accept` | 登录即可 | `internal/auth_system/members.go` |

---

## 2. V1 现状 vs. `Lal Lal V2` & V2 总档 逐项数据映射表

### 2.1 直接扩展现有 V1 表（5 张表，零平行表冗余）

| 现有 V1 表 | 对应 V2 总档 / `Lal Lal V2` 概念 | 处理策略 | 建议增量扩展字段（PostgreSQL） | 兼容性与约束说明 |
| :--- | :--- | :--- | :--- | :--- |
| **`ranches`** | 牧场财务基础参数（澳洲财年 7/1–6/30、币种） | **直接扩展** | `default_currency varchar(8) NOT NULL DEFAULT 'AUD'`、`fiscal_year_start_month smallint NOT NULL DEFAULT 7 CHECK (1..12)` | 全量默认值向后兼容；经纬度已有 `longitude`/`latitude` 可直接复用于天气缓存 |
| **`ranch_members`** | 方案 C 模块权限 + 数据范围 + V1 四角色预设 | **直接扩展** | `module_perms jsonb NULL`（含结构 `CHECK` 约束） | `NULL` 时严格按 `role` 走 V1 四角色预设，旧邀请码（`upper(left(id::text, 8))`）零破坏 |
| **`zones`** | 替代总档中的 `paddocks`（草场/耕地面积与用途） | **直接扩展** | `area_ha numeric(12,4) NULL CHECK (area_ha >= 0)`、`land_use varchar(24) NOT NULL DEFAULT 'PASTURE'`（`PASTURE`/`CROP`/`FODDER`/`YARD`/`OTHER`）、`enterprise_id uuid NULL`（复合 FK 指向 `enterprises`）、`extra_json jsonb NOT NULL DEFAULT '{}'::jsonb` | 继续保留 `boundary_geojson` 校验函数与 `version` 乐观锁；未来若用户画完多边形可由前端/后端回填估算 `area_ha` |
| **`flocks`** | **替代总档中的 `livestock_mobs`**（`Lal Lal V2` 羊群/牛群台账，含 Stock Return 预留字段） | **直接扩展** | `enterprise_id uuid NULL`（复合 FK 指向 `enterprises`）、`species varchar(16) NOT NULL DEFAULT 'SHEEP'`（`SHEEP`/`CATTLE`/`OTHER`）、`livestock_class varchar(40) NOT NULL DEFAULT ''`（如 `Ewes`/`Wethers`/`Lambs`/`Cows`/`Heifers`/`Bulls`）、`dse_per_head numeric(6,2) NULL`、`book_value_per_head numeric(12,2) NULL` | **关键约定**：保留 V1 已有 `number`、`name`、`breed`、`zone_id`、`quantity`、`health_status`、`status`、`version`；V2 启用异动台账后，`quantity` 作为当前存栏快照仅通过 `livestock_movements` 事务增量更新（不另建 `livestock_mobs`） |
| **`devices`** | 复用一期 `iot_devices`；数羊仪会话关联 | **无需新增业务列（保持只读观测）** | 保持现状（`product_type`、`zone_id`、`camera_sessions`、`unbound_at`） | **严禁**让 `ai_camera` 的 `camera_sessions` 自动修改 `flocks.quantity`；仅在人工确认盘点时生成一条 `livestock_movements`（`event_type='COUNT_ADJUST'`、`source_ref_type='CAMERA_SESSION'`、`source_ref_id` 存 `device_id` + `session_key`） |

> 注：`sheep`、`wool_batches`、`wool_records` 在 V2.0 **保持完全不变**，继续承接 V1 测毛仪与 RFID 个体检测数据，并通过 `flock_id`/`zone_id` 与 V2 资产/任务体系自然关联。

---

### 2.2 必须新建的 V2 表（11 张新表，全部对齐 PostgreSQL UUID + 复合 FK）

> 所有牧场级新表统一遵循：
> 1. `id uuid PRIMARY KEY DEFAULT gen_random_uuid()`
> 2. `ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT` + `UNIQUE (ranch_id, id)`
> 3. 跨表引用均采用复合外键 `FOREIGN KEY (ranch_id, <fk>) REFERENCES <table>(ranch_id, id) ON DELETE RESTRICT`
> 4. 支持 Flutter 离线创建的表统一包含 `client_uuid uuid NULL` + 部分唯一索引 `UNIQUE (ranch_id, client_uuid) WHERE client_uuid IS NOT NULL`
> 5. 金额统一 `numeric(14,2)`，数量/单价/面积统一 `numeric(12,4)`，禁止浮点

| 序号 | 新表名 | 所属模块 | 对应 `Lal Lal V2` / 业务语义 | 核心字段与外键映射（UUID 基线） | 生命周期 / 索引要点 |
| :---: | :--- | :--- | :--- | :--- | :--- |
| 1 | **`enterprises`** | 公共维度 | 业务线 / 利润中心（`Merino Breeding`、`Cattle Breeding`、`Barley`、`Fodder`、`Pasture`、`Overhead`） | `id uuid`、`ranch_id uuid`、`name varchar(80)`、`category text`（`SHEEP/CATTLE/CROP/FODDER/PASTURE/OVERHEAD`）、`unit_basis text`（`HEAD/DSE/HA/NONE`）、`is_active boolean DEFAULT true`、`created_at/updated_at` | 状态停用 `is_active`；索引 `(ranch_id, category, is_active)` |
| 2 | **`fixed_assets`** | 资产 | 机械/车辆/建筑/围栏/设施台账（如 `Tractor 1 - 155 Massey`、`Ute 2 - Landcruiser`） | `id uuid`、`ranch_id uuid`、`client_uuid uuid`、`asset_group text`（`BUILDING/VEHICLE/STRUCTURE/PLANT/EQUIPMENT`）、`sub_type varchar(40)`、`name varchar(100)`、`identifier varchar(64)`、`zone_id uuid NULL`（可选所在位置）、`status text`（`ACTIVE/MAINTENANCE/BROKEN/DISPOSED`）、`purchase_date date`、`purchase_cost numeric(14,2)`（**受 `finance` 脱敏守卫保护**）、`meter_type text`（`NONE/KM/HOURS`）、`meter_reading numeric(12,2)`、`photos jsonb DEFAULT '[]'`、`extra_json jsonb DEFAULT '{}'`、`version bigint DEFAULT 1`、`deleted_at timestamptz` | 软删除 `deleted_at`；唯一索引 `(ranch_id, client_uuid) WHERE client_uuid IS NOT NULL`；索引 `(ranch_id, asset_group, status) WHERE deleted_at IS NULL` |
| 3 | **`livestock_movements`** | 资产 | 畜群存栏异动与买卖流水（对接 `flocks`，为 V2.1 `Stock Return` 打底） | `id uuid`、`ranch_id uuid`、`client_uuid uuid`、`flock_id uuid NOT NULL`（**复合 FK 指向 `flocks(ranch_id, id)`**）、`event_type text`（`BIRTH/PURCHASE/SALE/DEATH/RECLASS/COUNT_ADJUST`）、`event_date date`、`headcount_delta integer`、`unit_price numeric(12,2)`、`total_amount numeric(14,2)`、`source_ref_type text`（`MANUAL/CAMERA_SESSION/FARM_TASK`）、`source_ref_id uuid NULL`、`source_ref_key varchar(128) NULL`（存 `camera_sessions` 的 session key）、`notes text`、`created_by uuid`、`created_at` | 追加审计日志（冲正用反向记录，不物理删除）；事务内同步累加 `flocks.quantity`；索引 `(ranch_id, flock_id, event_date)` |
| 4 | **`farm_tasks`** | 任务 | 畜牧/草场/维保现场工单（剪毛、驱虫、疫苗、喷药、施肥、机械与围栏维修） | `id uuid`、`ranch_id uuid`、`client_uuid uuid`、`enterprise_id uuid NULL`（复合 FK 指向 `enterprises`）、`task_category text`（`LIVESTOCK/PADDOCK/MAINTENANCE/GENERAL`）、`activity_code varchar(40)`、`title varchar(120)`、`target_type text`（`ZONE/FLOCK/FIXED_ASSET/DEVICE/NONE`，对齐 V1 真实命名）、`target_id uuid NULL`、`assignee_user_id uuid NULL`（FK 指向 `users(id)`）、`planned_date date`、`completed_at timestamptz`、`status text`（`TODO/IN_PROGRESS/DONE/CANCELLED`）、`planned_qty/actual_qty numeric(12,2)`、`qty_unit varchar(16)`、`weather_sensitive boolean DEFAULT false`、`photos jsonb DEFAULT '[]'`、`notes text`、`version bigint DEFAULT 1`、`deleted_at timestamptz` | 软删除 `deleted_at`；索引 `(ranch_id, status, planned_date)`、`(ranch_id, assignee_user_id, status)`（支撑 `assigned_only` 范围过滤）、`(ranch_id, target_type, target_id)` |
| 5 | **`task_cost_items`** | 任务 | 任务完工耗材与外包明细（如 `PLATINUM Drench`、`Urea`、机械配件） | `id uuid`、`ranch_id uuid`、`task_id uuid NOT NULL`（复合 FK 指向 `farm_tasks`）、`account_id uuid NULL`（复合 FK 指向 `finance_accounts`）、`item_name varchar(100)`、`quantity numeric(12,4)`、`unit varchar(16)`、`unit_cost numeric(12,4)`、`total_cost numeric(14,2)`、`synced_tx_id uuid NULL`（防重复转入财务流水） | 随任务校验；索引 `(ranch_id, task_id)` |
| 6 | **`finance_accounts`** | 财务 | 自定义会计科目树（预置 `Lal Lal V2` 澳洲模板，兼容 Xero/MYOB 科目码） | `id uuid`、`ranch_id uuid`、`parent_id uuid NULL`（复合 FK 指向自身）、`account_code varchar(24)`、`name varchar(100)`、`section text`（`INCOME/DIRECT_COST/LABOUR/OVERHEAD`）、`default_is_cash boolean DEFAULT true`、`sort_order integer DEFAULT 0`、`is_active boolean DEFAULT true` | 状态停用 `is_active`；唯一索引 `(ranch_id, account_code)`；`finance=ops` 时强制过滤 `section <> 'LABOUR'` |
| 7 | **`budget_plans`** | 财务 | 财年预算方案主表（兼容澳洲 7 月–次年 6 月财年） | `id uuid`、`ranch_id uuid`、`name varchar(100)`、`fiscal_year_start date`、`fiscal_year_end date`、`currency varchar(8) DEFAULT 'AUD'`、`status text`（`DRAFT/ACTIVE/ARCHIVED`）、`created_at/updated_at` | 状态归档 `ARCHIVED`；索引 `(ranch_id, fiscal_year_start, status)` |
| 8 | **`budget_lines`** | 财务 | 月度预算明细行（采纳 Codex 纠偏 #5：灵活可解释驱动模型） | `id uuid`、`ranch_id uuid`、`plan_id uuid`、`enterprise_id uuid`、`account_id uuid`（均为复合 FK）、`month_date date`（存每月 1 号）、`calc_mode text`（`FIXED/DRIVER`）、**`driver_type text NULL`**（如 `PER_HEAD_TREATMENT` / `PER_HA_INPUT` / `LABOUR_HOURS` / `PERCENT_OF_BASE`）、**`driver_params jsonb NOT NULL DEFAULT '{}'::jsonb`**（按驱动类型存 `headcount/times/ratio/unit_price` 或 `area_ha/rate_per_ha/freight_per_ton/spreading_per_ha` 或 `hours/hourly_rate/super_rate`）、`budget_amount numeric(14,2)`（服务端按驱动公式重算落库）、`is_cash boolean DEFAULT true`、`notes varchar(255)` | 索引 `(ranch_id, plan_id, month_date, enterprise_id, account_id)`；避免写死 3 列无法承接 `Lal Lal V2` 里的施肥运费+撒施费、薪资+Super 等复合公式 |
| 9 | **`finance_transactions`** | 财务 | 实际经营收支与现金流水表（承接手工记账、任务完工转入、畜群买卖、CSV 导入） | `id uuid`、`ranch_id uuid`、`client_uuid uuid`、`tx_date date`、`enterprise_id uuid`、`account_id uuid`（复合 FK）、`direction text`（`IN/OUT`）、`quantity numeric(12,4)`、`unit varchar(16)`、`unit_price numeric(12,4)`、`amount numeric(14,2)`、`is_cash boolean DEFAULT true`、`status text`（`PENDING_REVIEW/CONFIRMED/VOID`）、`source_type text`（`MANUAL/FARM_TASK/LIVESTOCK_MOVEMENT/CSV_IMPORT`）、`source_id uuid NULL`、`asset_type text NULL`（`ZONE/FLOCK/FIXED_ASSET/DEVICE`）、`asset_id uuid NULL`、`counterparty varchar(100)`、`invoice_no varchar(64)`、`receipt_photos jsonb DEFAULT '[]'`、`created_by uuid`、`reviewed_by uuid`、`deleted_at timestamptz` | 状态作废 `VOID` + 软删除 `deleted_at`；索引 `(ranch_id, status, tx_date, enterprise_id, account_id)`、`(ranch_id, asset_type, asset_id)` |
| 10 | **`market_price_snapshots`** | 外部缓存（解耦阶段） | MLA 牛羊市场参考价快照（全局共享，不绑单牧场） | `id uuid`、`source varchar(32)`（`MLA`）、`indicator_code varchar(64)`、`species varchar(16)`、`region varchar(64)`、`price_date date`、`price_value numeric(12,4)`、`unit varchar(24)`、`raw_json jsonb`、`fetched_at timestamptz` | 唯一索引 `(source, indicator_code, region, price_date)`；按需阶段接入，不阻塞 V2.0 核心上线 |
| 11 | **`ranch_weather_cache`** | 外部缓存（解耦阶段） | Google Maps Weather 按牧场坐标缓存 7 天预报 | `id uuid`、`ranch_id uuid`（FK 指向 `ranches`）、`forecast_date date`、`temp_min/temp_max numeric(6,2)`、`rain_prob numeric(5,2)`、`rain_mm numeric(8,2)`、`wind_kph numeric(6,2)`、`condition_code varchar(40)`、`fetched_at timestamptz` | 唯一索引 `(ranch_id, forecast_date)`；按需阶段接入，API 失败降级读缓存 |

### 2.3 V2.0 与 V2.1 财务口径边界（对照 `Lal Lal V2`）

* **V2.0 报表边界**：仅产出 **经营收支报告（Operating Income & Expense）**、**现金流视图（`is_cash = true`）** 与 **月度 Budget vs Actual 偏差表**。
* **V2.1 延后边界**：在 `livestock_movements` + `flocks.book_value_per_head` / `dse_per_head` 形成完整 `Stock Return`（期初 + 出生 - 销售 + 购买 + 转群分类 - 死亡 = 期末及存货重估 `MII`）和自产饲草 `Fed Out` 内部转拨核算前，**不对外输出“全牧场 P&L 净利润”**，避免与澳洲商业牧场会计师口径冲突。

---

## 3. 现有鉴权中间件核对与最小侵入改造点

### 3.1 仓库真实鉴权链路核对

经逐行核对 `backend/internal/server/router.go`、`backend/internal/auth_system/service.go`、`backend/internal/auth_system/members.go`、`backend/internal/auth_system/authorization.go` 与 `backend/internal/platform/http.go`，当前真实执行链路如下：

1. **身份认证（`auth_system/service.go` -> `Authenticate()`）**：解析 `Authorization: Bearer <userId>.<sessionId>.<secret>`，校验 `users.auth_sessions` 后将 `p.Identity{UserID, SessionID}` 写入 `c.Set("identity", ...)`。
2. **牧场作用域、事务与角色校验（`platform/http.go` -> `App.Handle` / `handle`，第 59–197 行）**：
   * 从路径参数取 `r.RanchID = c.Param("ranchId")`（并校验路径所有非 `photoIndex` 参数为合法 UUID）。
   * 除 `ingestWoolRecords` 外自动开启 DB 事务并执行 `LockRanch(ctx, tx, r.RanchID)`。
   * 调用 `Require(ctx, r.DB, r.Identity.UserID, r.RanchID, Read)`（第 227–239 行）执行 `SELECT role FROM ranch_members WHERE ranch_id=$1 AND user_id=$2 AND status='active'`。
   * 调用 `pathResources(r)`（第 205–222 行）逐一验证路径参数（`zoneId`、`flockId`、`deviceId`、`batchId`、`sheepId`、`memberId`、`recordId`）是否归属当前 `r.RanchID`。
   * 比对 `r.Role` 是否在路由声明的 `roles []string` 中（4 组常量：`p.Read`、`p.Maintain`、`p.Import`、`p.Owner`）。
   * 解码 JSON 请求体，经 `a.Contract.Validate(operation, b)` 做 OpenAPI 契约校验，并调用 `NormalizeReferences(b)` 规范化 UUID 字段小写。
3. **成员管理特判（`auth_system/members.go` -> `canManageMember`）**：`p.Maintain` 基础上额外限制：`admin` 不可修改/移除 `owner` 或其他 `admin`。
4. **未接入路由的文件**：`backend/internal/auth_system/authorization.go` 中的 `GuardRanchAccess` / `RequireRead` 等仅为纯函数测试辅助，**并未挂载到 Gin 路由**。

> **结论**：V2 总档 Rev 1 提到的 `middleware/ranch_scope.go` 与 `X-Ranch-Id` 请求头在仓库中并不存在。最小侵入做法是在 **`platform/http.go`** 上做平滑扩展，完全保留 `/ranches/:ranchId/...` 路由规范与 `App.Handle` 现有签名。

---

### 3.2 升级后的 `module_perms` 结构（`level + scope + sensitive` 正交拆分）

针对 `task`（`read` vs `assigned_only`）以及 `finance`（`operate` 可写不可看敏感 vs `read` 只读可看敏感）两处非线性冲突，将 `ranch_members.module_perms`（PostgreSQL `jsonb NULL`）定义为完全正交的结构：

```json
{
  "iot":     { "level": "operate" },
  "asset":   { "level": "admin" },
  "task":    { "level": "operate", "scope": "assigned_only" },
  "finance": { "level": "operate", "sensitive": false }
}
```

#### 各模块正交权限定义

| 模块键 | `level` 枚举（严格偏序，可做 `>=` 判定） | 正交扩展维度 | 权限边界说明 |
| :--- | :--- | :--- | :--- |
| **`iot`** | `none` < `read` < `operate` < `admin` | — | **服从 `Ling Next` 边界**：`read` 看报告；`operate` 对应 V1 `Import`（批次/测毛/数羊仪上传）；`admin` 仅管理设备在牧场内的业务关联（别名、关联分区/草场与用途）。设备绑定、转移、解绑与技术生命周期归 `Ling Next`，不纳入 Go 后端牧场权限 |
| **`asset`** | `none` < `read` < `operate` < `admin` | — | `read` 看草场/固定资产/畜群；`operate` 允许现场报修与登记畜群异动；`admin` 允许增删改草场/固定资产/畜群台账 |
| **`task`** | `none` < `read` < `operate` < `admin` | `scope`: **`all` \| `assigned_only`** | `level` 管动作（`read` 仅查看、`operate` 可执行完工与填耗材、`admin` 可建/派/改/取消）；`scope` 管可见与可操作记录集（`assigned_only` 仅限 `assignee_user_id = 当前用户`） |
| **`finance`** | `none` < `read` < `operate` < `admin` | `sensitive`: **`false` \| `true`** | `level` 仅控制读写能力（`read` 只读、`operate` 审核流水/录直接收支/维护预算、`admin` 模板/科目树/导出）；`sensitive` 独立控制 `LABOUR` 薪资科目、`fixed_assets.purchase_cost` 与全盘经营净汇总可见性 |

> **关键消除冲突示例**：
> * **投资人 / 外部顾问**：`finance = { "level": "read", "sensitive": true }`（能看 `LABOUR` 与资产原值，但调用任意财务写/审核接口一律被 `level >= operate` 拦截返回 `403`）。
> * **农场经理**：`finance = { "level": "operate", "sensitive": false }`（能审核流水、维护非薪资预算，但看不到 `LABOUR` 与 `purchase_cost`）。
> * **只读访客 vs 一线外包工**：`task = { "level": "read", "scope": "all" }` vs `{ "level": "operate", "scope": "assigned_only" }`，彻底解耦动作与范围。

#### V1 四角色一键预设兜底表（`module_perms IS NULL` 或旧邀请码加入时自动解析）

| V1 `role` | `iot` | `asset` | `task` | `finance` | 备注 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`owner`** | `admin` | `admin` | `admin` / `all` | `admin` / `sensitive=true` | **代码硬编码强制全权**，忽略 `module_perms` 降级；唯一拥有删牧场/转让权限 |
| **`admin`**（农场经理默认） | `admin` | `admin` | `admin` / `all` | `operate` / `sensitive=false` | 默认屏蔽 `LABOUR` 薪资与资产购置原值，老板可手动开启 `sensitive=true` 或升至 `admin` |
| **`operator`**（牧场工人默认） | `operate` | `operate` | `operate` / `assigned_only` | `none` / `sensitive=false` | 现场作业与设备上传，仅看本人任务，不触碰财务 |
| **`viewer`**（只读默认） | `read` | `read` | `read` / `all` | `none` / `sensitive=false` | 默认仅看运营；调 `finance={read, sensitive:true}` 为顾问，调 `finance={admin, sensitive:true}` 为外聘会计 |

---

### 3.3 Go 后端最小侵入改造点清单（7 处精准落点）

| 序号 | 目标文件 / 位置 | 改造方式 | 兼容性与影响评估 |
| :---: | :--- | :--- | :--- |
| **1** | **新迁移 `000013_v2_foundation.sql`** | `ALTER TABLE ranch_members ADD COLUMN module_perms jsonb NULL` + 增加校验函数 `ranch_module_perms_valid(jsonb)` 的 `CHECK` 约束 | 存量行全为 `NULL`，零停机迁移，旧邀请码与 `ranch_members` 查询不受影响 |
| **2** | **`backend/internal/platform/perms.go`**（新增约 120 行纯逻辑文件） | 定义 `ModulePerms`、`TaskPerm{Level, Scope}`、`FinancePerm{Level, Sensitive}`、`PermReq{Module, MinLevel, RequireSensitive}`、`DefaultPermsForRole(role)`、`ResolvePerms(role, rawJSON)`、`Allows(req)` 及 `CanSeeFinanceSensitive()` | 纯内存解析，无外部依赖，便于单测覆盖 4 种澳新岗位及财务两类反向越权用例 |
| **3** | **`backend/internal/platform/http.go`**（`Request` 结构体与 `Require`） | ① `Request` 增加字段 `Perms ModulePerms`；② `Require`（或新增 `loadMemberAccess`）改为 `SELECT role, module_perms FROM ranch_members WHERE ranch_id=$1 AND user_id=$2 AND status='active'`，解析后写入 `r.Role` 与 `r.Perms` | 仅多读 1 个可空列，原 `App.Handle` 签名与所有 V1 路由调用方 **0 行改动** |
| **4** | **`backend/internal/platform/http.go`**（新增 `App.HandlePerm`） | 在 `App.Handle` 旁新增 `App.HandlePerm(operation string, status int, req PermReq, fn Endpoint)`，共用同一套 `handle` 事务/`LockRanch`/`pathResources`/OpenAPI 校验主干，仅将角色列表比对替换为 `r.Perms.Allows(req)` | **V1 旧路由继续跑 `Handle` 零回归风险**；V2 新路由全量用 `HandlePerm` |
| **5** | **`backend/internal/platform/http.go`**（`pathResources` 与 `NormalizeReferences`） | ① `pathResources` 映射表增量加入 V2 路径参数（`enterpriseId->enterprises`、`assetId->fixed_assets`、`taskId->farm_tasks`、`planId->budget_plans`、`txId->finance_transactions`、`accountId->finance_accounts`）；② `NormalizeReferences` 增量加入 `enterprise_id`、`asset_id`、`task_id`、`plan_id`、`account_id`、`client_uuid`、`assignee_user_id` | 自动继承 V1 的全链路跨牧场防越权能力，无需在各业务 Handler 重复写租户归属检查 |
| **6** | **业务层守卫（`task.scope` + `finance.sensitive` 脱敏）** | ① `task` 列表/详情/完工接口读取 `r.Perms.Task.Scope`：若为 `assigned_only`，列表 SQL 强制拼接 `AND assignee_user_id = $user_id`，详情/完工校验 `task.AssigneeUserID == r.Identity.UserID`；② `finance` 科目/预算/报表接口若 `!r.Perms.CanSeeFinanceSensitive()`，SQL 层强制 `AND a.section <> 'LABOUR'` 且禁止写入 `LABOUR` 科目；③ `fixed_assets` 序列化若 `!r.Perms.CanSeeFinanceSensitive()`，后端直接省略/置空 `purchase_cost` | 服务端硬隔离，绝不依赖前端隐藏 |
| **7** | **`auth_system/members.go` 与 `ranch_zone/service.go`** | ① `members.go` 在成员列表/详情返回解析后的 `effective_perms` 与原始 `module_perms`，并在 `PATCH /ranches/:ranchId/members/:memberId` 支持更新 `module_perms`（沿用 `canManageMember` 保护，且 `owner` 不可被修改 `module_perms`）；② `ranch_zone/service.go` 的 `remove()` 空牧场校验清单补充 V2 牧场表，防止含 V2 数据时触发裸外键报错 | 复用现有成员管理接口与错误码体系，减少前后端联调面 |

---

## 4. V2 落地状态与后续方向

1. **M0 已实现**：迁移 `000013_v2_foundation.sql`、模块权限解析、`App.HandlePerm`、成员权限更新、`enterprises` API、Web 权限编辑与业务线页、Flutter `effective_perms` 读取缓存均已纳入实现。
2. **后续 M1–M4**：按 `docs/v2_execution_backlog.md` 依赖顺序推进。M3 财务模块仍须先复核并定稿 `docs/v2_finance_template_spec.md`。
