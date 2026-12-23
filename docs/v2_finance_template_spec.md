# Moxton Ranch V2.0 · 澳洲标准财务模板与预算驱动规格书（草稿）

> **文档定位**：M3 财务模块开工前的核心规格文档，定义 `Lal Lal V2` 模板映射规则、`driver_type` 数学公式、取整精度、经营收支与现金报告口径边界。
> **状态说明（重要）**：本草稿已完成公式架构、口径规则、权限隔离边界与核对框架；由于当前文档起草环境无法直接脚本解析 `docs/Budget Model - Lal Lal V2.xlsx` 隐藏工作表与逐格公式，**第 2 节与第 6 节标注 `[待 Codex 复核工作簿填入]` 的具体单元格范围、隐藏表清单与基准预期金额，须由 Codex 读取本地 `.xlsx` 逐格核实回填后定稿，方可作为 M3 实施依据**。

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

## 2. 工作簿 Sheet 映射与剔除核对表（待 Codex 读取 `.xlsx` 复核定稿）

> 请 Codex 扫描 `docs/Budget Model - Lal Lal V2.xlsx` 全部工作表（含 `sheet_state = hidden / veryHidden`），补全下表并确认无遗漏后将本文档状态改为「已定稿」：

| 工作表名称 | 可见状态 | V2.0 归属（纳入 / V2.1 预留 / 剔除） | 映射到系统表 / 备注 |
| :--- | :--- | :--- | :--- |
| `Monthly P&L`（`A1:AL280`） | visible | 纳入（仅经营收支与现金口径） | `finance_accounts` + `budget_lines` + `operating-bva` 对账基准 |
| `Stock Return_Sheep`（`B3:AT260`） | visible | V2.1 预留（V2.0 仅核对畜群分类与异动事件） | `flocks.livestock_class` / `dse_per_head` / `livestock_movements` |
| `[待 Codex 复核工作簿填入：其余可见/隐藏工作表清单]` | `visible / hidden` | `[纳入 / V2.1 / 剔除]` | `[对应科目组、驱动假设或剔除原因]` |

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
| **`INCOME`** | `40000–49999` | `true` | 非敏感（`ops/operate` 可见） | `41010` 羊毛销售、`41020` 羊只销售、`42010` 肉牛销售、`43010` 谷物/饲草销售 |
| **`DIRECT_COST`** | `50000–59999` | `true` | 非敏感（`ops/operate` 可见） | `51010` 剪毛与修尾外包、`51020` 驱虫与动物保健、`51030` 兽药疫苗、`52010` 化肥与运费撒施、`52020` 农药喷洒、`52030` 种子与农机外包、`53010` 牲畜采购与运费佣金 |
| **`LABOUR`** | `60000–60999` | `true` | **严格敏感（仅 `sensitive=true` 可见）** | `60010` 管理层薪资、`60020` 常驻员工薪资、`60030` 临时工工资、`60040` 养老金（Superannuation）、`60050` 工伤险（WorkCover） |
| **`OVERHEAD`** | `61000–69999` | `true` | 非敏感（`ops/operate` 可见） | `61010` 机械与车辆维修保养、`61020` 燃油与润滑油、`61030` 围栏与水电设施维修、`62010` 市政税费（Rates）、`62020` 农场保险、`62030` 会计与顾问费 |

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

## 6. `Lal Lal V2` 回算验收基准用例（待 Codex 读取工作簿填充预期值）

> 请 Codex 从 `docs/Budget Model - Lal Lal V2.xlsx` 抽取以下 3 组真实样例填入预期金额，作为 M3 自动化集成测试的黄金断言（误差必须为 `0.00`）：

1. **用例 A（`PER_HEAD_TREATMENT` 畜牧直接成本）**：抽取 `Merino Breeding` 某一月份的驱虫或剪毛预算行 → 填入 `headcount`、`times`、`ratio`、`unit_price` 与 `[待 Codex 填入：工作簿预期 AUD 金额]`。
2. **用例 B（`PER_HA_INPUT` 草场/种植含运费撒施费）**：抽取某一月份施肥或喷药预算行 → 填入 `area_ha`、`rate_per_ha`、`unit_price`、`freight_per_unit`、`application_cost_per_ha` 与 `[待 Codex 填入：工作簿预期 AUD 金额]`。
3. **用例 C（`LABOUR` 敏感隔离 + 经营现金汇总）**：抽取含 `LABOUR`（含 Super）与 `OVERHEAD` 的完整月度切片 → 分别核对 `sensitive=true` 的全口径经营净现金与 `sensitive=false` 过滤 `LABOUR` 后的可见成本小计 `[待 Codex 填入：两组预期 AUD 金额]`。
