# Moxton Ranch V2.0 · 澳洲标准财务模板与预算驱动规格书（已定稿）

> **文档定位**：M3 财务模块核心规格文档，定义 `Lal Lal V2` 模板映射规则、`driver_type` 数学公式、取整精度、经营收支与现金报告口径边界。
> **状态说明**：已使用本地 Python `openpyxl` 扫描工作簿全部 42 张工作表，包含 hidden 工作表。规格映射与黄金用例已按工作簿数据完成复核。

---

## 1. 工作簿范围与剔除规则（`Budget Model - Lal Lal V2.xlsx`）

`Budget Model - Lal Lal V2.xlsx` 是澳洲维州商业农牧混合牧场的完整预算模型。为避免把历史草案、隐藏辅助表或 V2.1 存货精算表误引入 V2.0 首版模板，执行以下边界规则：

| 工作簿内容类别 | V2.0 模板处理策略 | 说明 |
| :--- | :--- | :--- |
| **业务线清单与主科目结构**（对应 `Monthly P&L!A1:AL280` 等主经营视图） | **纳入 V2.0 预置模板** | 抽象为 `enterprises` + `finance_accounts`（`INCOME` / `DIRECT_COST` / `LABOUR` / `OVERHEAD`） |
| **月度预算假设与驱动参数**（畜牧处理、草场施肥/打药、人工薪资等） | **纳入 V2.0 `DRIVER` 引擎** | 映射为第 3 节定义的 4 种标准 `driver_type` + `driver_params jsonb` |
| **牛羊存栏回报与生物资产估值**（如 `Stock Return_Sheep!B3:AT260` 及牛群对应表） | **V2.0 仅承接基础台账字段，不纳入自动 P&L 精算** | V2.0 用 `flocks` + `livestock_movements` 沉淀期初/出生/买卖/死亡/转群/盘点事件，完整 `Stock Return` 与 `MII` 存货变动留至 V2.1 |
| **草场年度轮作/播种面积/产量计划表** | **V2.0 不建年度轮作表，改为手工月度面积驱动** | `zones.area_ha` / `land_use` 仅作静态参考，V2.0 `PER_HA_INPUT` 直接读取用户录入的月度作业面积；年度轮作表 `zone_season_plans` 留至 V2.1 |
| **隐藏工作表 / 旧版本方案 / 一次性手工调账辅助页** | **明确剔除，不进入模板** | 避免脏数据与重复科目进入默认模板 |

---

## 2. 工作簿 Sheet 映射与剔除核对表（已复核全部 42 张）

> 映射按工作簿内容用途归类。数字序号范围表示逐张扫描并归为同一类的工作表。

| 工作表名称 | 可见状态 | V2.0 归属（纳入 / V2.1 预留 / 剔除） | 映射到系统表 / 备注 |
| :--- | :--- | :--- | :--- |
| `Charts` | visible | 剔除 | 图表展示页，不承载独立业务数据 |
| `Book Value` | hidden | V2.1 预留 | 生物资产账面价值与存货估值 |
| `Summary`、`Summary_Detail` | visible | V2.1 预留 | 跨业务汇总、估值结果及汇总明细 |
| `Monthly P&L` | visible | 纳入 | 经营预算与经营收支基准，V2.0 排除存货变动行 |
| `Benchmark` | hidden | 剔除 | 方案比较辅助页 |
| `Enterprise Check Sheet` | visible | 剔除 | 企业分配校验辅助页 |
| `Sheep Summary`、`Cattle Summary`、`Crop Summary`、`Fodder Summary`、`Pasture Summary` | visible / hidden | V2.1 预留 | 畜群、作物、饲草与牧草存栏及估值汇总 |
| `Enterprise` | visible | 纳入 | 业务线名称与经营分类，映射 `enterprises` |
| `Paddock List` | visible | V2.1 预留 | 地块面积与年度作物计划；V2.0 仅引用 `zones.area_ha` |
| `Assumption_Overhead` | visible | 纳入 | 间接成本月度假设与预算驱动 |
| `Stock Return_Sheep`、`Stock Return_Cattle` | visible | V2.1 预留 | 存栏与异动核对，映射 `flocks` / `livestock_movements` |
| `Sheet1` | visible | 剔除 | 一次性手工销售/实际数据页，不作默认预算模板 |
| `Assumption_Sheep`、`Assumption_Cattle` | visible | 纳入 | 羊牛经营假设、剪毛、驱虫等成本驱动 |
| `Sheep#1` 至 `Sheep#6`、`Cattle#1` 至 `Cattle#6` | hidden | V2.1 预留 | 羊牛批次的逐群存栏工作表 |
| `Crop#1 Red Wheat`、`Crop#2 Barley`、`Fodder#1`、`Fodder#2` | visible | 纳入 | 作物/饲草业务线面积、投入及费用驱动 |
| `Crop#3` 至 `Crop#5`、`Fodder#3` 至 `Fodder#5` | hidden | V2.1 预留 | 隐藏作物/饲草轮作与备用地块方案 |
| `Pasture#1` 至 `Pasture#5` | hidden | V2.1 预留 | 隐藏牧草轮作与备用地块方案 |

---

## 3. 预置澳洲标准模板结构（纯畜牧 / 农牧混合两套预设）

`POST /api/v2/ranches/:ranchId/finance/templates/apply` 支持两套预设：`AU_LIVESTOCK_ONLY`（纯畜牧）与 `AU_MIXED_FARM`（农牧混合，基于 `Lal Lal V2`）。

### 3.1 预置业务线（`enterprises`）

| 模板标识 | `name` | `category` | `unit_basis` | 适用预设 |
| :--- | :--- | :--- | :--- | :--- |
| `ent_sheep` | `Merino Breeding`（或 `Sheep Enterprise`） | `SHEEP` | `HEAD` | 两者 |
| `ent_cattle` | `Cattle Breeding` | `CATTLE` | `HEAD` | 两者 |
| `ent_crop` | `Cropping (Barley / Wheat)` | `CROP` | `HA` | 仅 `AU_MIXED_FARM` |
| `ent_fodder` | `Fodder & Hay` | `FODDER` | `HA` | 仅 `AU_MIXED_FARM` |
| `ent_pasture` | `Pasture Maintenance` | `PASTURE` | `HA` | 两者 |
| `ent_overhead` | `Farm Overhead` | `OVERHEAD` | `NONE` | 两者 |

### 3.2 科目树分组与 Xero/MYOB 风格编码段（`finance_accounts`）

| `section` | 编码段规范 | `default_is_cash` | 敏感分级（`finance.sensitive`） | 典型科目示例（具体子科目由 Codex 对照 `Monthly P&L` 补全） |
| :--- | :--- | :---: | :---: | :--- |
| **`INCOME`** | 工作簿实际收入编码，如 `41010`、`41020–44001` | `true` | 非敏感（`ops/operate` 可见） | 羊毛、羊牛、作物与代牧销售收入 |
| **`DIRECT_COST`** | 工作簿实际编码，如 `51003–560xx` | `true` | 非敏感（`ops/operate` 可见） | 羊牛养殖、农作投入与直接作业成本 |
| **`LABOUR`** | 工作簿实际编码 `65010–65030` | `true` | **严格敏感（仅 `sensitive=true` 可见）** | 农场工资、临工、养老金（Superannuation）及工伤险 |
| **`OVERHEAD`** | 工作簿实际编码 `61010–64008` | `true` | 非敏感（`ops/operate` 可见） | 燃油、维修、保险、市政费用、专业与行政费用 |

> **幂等与防重约束**：重复调用 `templates/apply` 时，按 `(ranch_id, account_code)` 与 `(ranch_id, name)` 执行幂等检查（已存在则跳过或返回 `409 TEMPLATE_ALREADY_APPLIED`，不产生重复科目）。

---

## 4. 预算计算引擎规范（`FIXED` + 4 种 `DRIVER` 公式与取整规则）

### 4.1 数值精度与取整规则（全局统一）
* **中间计算**：使用高精度十进制库（Go `shopspring/decimal` 或同等定点数库），**严禁使用 `float64`** 参与预算与报表累加。
* **行级落库取整**：每条 `budget_lines.budget_amount` 在服务端计算完成后，统一按 **四舍五入至分（`RoundHalfUp(2)`，存入 `numeric(14,2)`）** 落库。
* **汇总口径**：月度汇总、业务线汇总与财年汇总均直接对已落库的 `budget_amount`（`numeric(14,2)`）求和，确保界面展示的“各明细行之和 === 总计行”，不出现 0.01 尾差。
* **季节/月度分配**：V2.0 每条 `budget_lines` 精确绑定一个 `month_date`（当月 1 号，且必须在所属 `budget_plans` 的 `[fiscal_year_start, fiscal_year_end]` 范围内）；前端“按年均摊到 12 个月”属于编辑期辅助拆分（尾差计入财年最后一个月，使 12 个月之和严格等于输入年预算），落库仍为 12 条独立月度行。

### 4.2 四种标准 `driver_type` 公式与 `driver_params` 契约

| `driver_type` | 适用业务场景 | `driver_params` 必填键（`jsonb`） | 服务端精确计算公式 |
| :--- | :--- | :--- | :--- |
| **`PER_HEAD_TREATMENT`** | 剪毛、驱虫、疫苗、喷药沐浴、按头买卖佣金 | `headcount`（>=0）、`times`（>=0，默认 1）、`ratio`（0..1，默认 1）、`unit_price`（>=0） | `headcount × times × ratio × unit_price` |
| **`PER_HA_INPUT`** | 施肥、播撒石灰、喷药、播种（**V2.0 首版面积为人工录入月度值**） | `area_ha`（>=0）、`rate_per_ha`（>=0，如吨/公顷或升/公顷）、`unit_price`（>=0）、可选 `freight_per_unit`（默认 0）、可选 `application_cost_per_ha`（默认 0，如撒施/喷施费） | `area_ha × (rate_per_ha × (unit_price + freight_per_unit) + application_cost_per_ha)` |
| **`LABOUR_HOURS`** | 临时工/剪毛辅助工/按时计薪（含澳洲 Super） | `hours`（>=0）、`hourly_rate`（>=0）、可选 `on_cost_rate`（默认 0，如 Super 0.12） | `hours × hourly_rate × (1 + on_cost_rate)` |
| **`PERCENT_OF_BASE`** | 销售佣金、行业征费（MLA Levy）、管理费提成 | `base_amount`（>=0）、`rate`（0..1） | `base_amount × rate` |

* **`calc_mode = 'FIXED'`**：`driver_type` 必须为 `NULL`，`driver_params` 为 `{}`，直接使用用户提交的 `budget_amount`（`>= 0`）。
* **参数校验**：任何负值、超范围比例、缺失必填键或未知 `driver_type` 均由服务端直接拒绝返回 `400 VALIDATION_ERROR`。

---

## 5. 经营收支与现金报告口径边界（V2.0 `operating-bva`）

| 报表维度 | 纳入数据 | 明确排除数据 |
| :--- | :--- | :--- |
| **预算列（Budget）** | 指定 `plan_id` 下对应月份、业务线、科目的 `budget_lines.budget_amount`；当 `cash_only=true` 时仅含 `is_cash = true` | 非本方案、`LABOUR`（当请求者 `finance.sensitive = false` 时强制排除） |
| **实际列（Actual）** | `finance_transactions` 中 `status = 'CONFIRMED'` 且 `deleted_at IS NULL` 的记录；按 `tx_date` 归属财年月份；`cash_only=true` 时仅含 `is_cash = true` | `PENDING_REVIEW`（未审核不入实际）、`VOID`、`deleted_at IS NOT NULL`；`LABOUR`（当 `sensitive = false` 时排除） |
| **偏差列（Variance）** | 收入类（`INCOME`）：`Actual - Budget`（正数为超收有利）；成本类（`DIRECT_COST`/`LABOUR`/`OVERHEAD`）：`Budget - Actual`（正数为节支有利） | — |
| **汇总行控制** | `sensitive = true`：展示分项小计 + **经营净现金/净收支（Operating Net Cash / Operating Surplus）**；**明确不命名为“完整 P&L 净利润”**，并在报表元数据返回 `excludes_stock_valuation: true` | `sensitive = false`：**仅返回 `INCOME`、`DIRECT_COST`、`OVERHEAD` 各自小计，彻底省略 `LABOUR` 分组与全牧场总净收支行** |

---

## 6. `Lal Lal V2` 回算验收基准用例（AUD）

> 数据来自工作簿公式缓存结果及明细单元格。驱动公式先按未舍入精度计算，再按 `RoundHalfUp(2)` 取整。

1. **用例 A（`PER_HEAD_TREATMENT`）**：`Assumption_Sheep!D10:G10` 的 M Ewes 剪毛，`headcount=4965`、`times=1`、`ratio=1`、`unit_price=11.00`，预期 `AUD 54,615.00`。计算 `4965 × 1 × 1 × 11`。
2. **用例 B（`PER_HA_INPUT`）**：`Crop#1 Red Wheat!D76:J76` 的 Urea 材料，`area_ha=15`、`rate_per_ha=0.2411`、`unit_price=900`、`freight_per_unit=0`、`application_cost_per_ha=0`，预期 `AUD 3,254.85`。计算 `15 × 0.2411 × 900`。
3. **用例 C（`LABOUR` 敏感隔离 + 经营现金汇总）**：`Monthly P&L` 的 2025-07（M 列）中，`INCOME=3,400.00`、`DIRECT_COST=74,531.50`、`LABOUR=29,436.68693`、`OVERHEAD=191,794.16667`。按分落库后（各人工科目分别取整后求和），敏感视图全口径经营净现金为 `AUD -292,362.36`。非敏感视图省略 `LABOUR` 与全牧场净收支行，可见 `OVERHEAD` 小计为 `AUD 191,794.17`，可见成本合计（`DIRECT_COST + OVERHEAD`）为 `AUD 266,325.67`。

非敏感用例只断言允许展示的成本小计，不向响应暴露人工或全牧场净额。
