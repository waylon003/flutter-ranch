# 项目协作规范

## 项目定位与 Ling Next 职责边界

`moxton-Ranch-rebuild` 专注面向澳新客户的牧场业务端，范围包括牧场 Web 工作台、Flutter 离线优先 App 和 Go 业务 API，承担海外客户登录、2D/3D 卫星图分区、任务中心、农资库存与休药期（WHP/ESI）、畜群与羊只档案、测毛、数羊、固定资产、牧场日历、财务对账及牧场成员协作。

公司内部已有独立的通用后台与物联网底座 `Ling Next`，技术栈为 Java 21、Spring Boot 4、PostgreSQL、EMQX MQTT，已有账号/组织/租户、RBAC 与数据范围、文件与通知、审计、工作流审批、Ed25519 设备身份与激活、设备绑定与转移、遥测/影子/命令、边缘离线补传、告警规则、固件试点 OTA 等能力。本仓库不重复开发 MQTT 运维、固件 OTA 批次、多级审批工作流、采购销售或财务关账，也不继续扩展重型内部运营后台。

- Web 端 `/admin` 页面（`apps/web_admin/src/admin/`）已移除；当前仅暂留 Go 侧 `/api/admin/v1`（`backend/internal/admin/`）接口，后续由 `Ling Next` 统一收口并通过内部 Service Token 代理调用。
- 设备台账及状态后续通过公开 HTTP/Webhook 与 `Ling Next` 单向对接，不跨库直连，不合并海外牧场客户账号与公司内部员工账号。
- 设备技术身份、租户绑定、凭据、通信和技术生命周期以 `Ling Next` 为权威。牧场侧只维护设备所在牧场、分区、安装位置、用途及测毛业务关联，不复制设备主数据或直接访问物联网内部表。
- 跨域调用只使用公开 DTO、服务接口或事件契约。设备绑定、转移、解绑和状态变化须保留历史，不能把设备标识已知等同于可访问或可操作。

## 代码与接口开发铁律

1. **上线前单字段规范（严禁双字段兼容补丁）**：项目处于正式上线前阶段，涉及 API 请求/响应字段、数据库列、枚举或路由时，必须先核实后端结构体与 SQL migration 的唯一规范定义，全端直接对齐，严禁编写双字段兼容兜底（如新旧字段并存或 fallback）或保留废弃字段。
2. **受保护本地文件**：开发与 `git add` 提交时，不得修改或误暂存仓库原有的 4 个羊毛兼容测试文件、`backend/.env` 以及 `tmp/` 目录。

## 活文档与验收断言同步机制

1. **唯一事实源**：当前生效口径以根目录 `AGENTS.md`、各端 `README.md`、以及最新业务/接口对齐文档（`tmp/ranch_development_plan.md`、`tmp/iot_interface_alignment_checklist.md`，归档整理后统一收口至 `docs/CURRENT_SPEC.md`）为准。
2. **禁止参考过期历史文档**：`docs/` 下早期阶段记录及 `docs/archive/` 中的归档文件仅作历史背景参考，**不得**作为当前接口、计量单位（如地图面积单位现行统一为澳新 `ha` / `ac`）或 UI 验收依据。
3. **改动同步更新**：凡修改 API 字段、业务枚举、计量单位、页面路由、角色权限、内置任务模板或构建部署步骤，必须在同一轮提交中同步更新对应的活文档及受影响的自动化测试/E2E 断言。
4. **收尾必报**：每次完成任务汇报时，附带一行：`文档同步：已更新 <文件路径> / 本次不涉及活文档变更`。

## Flutter UI 强制技能

本项目的指定 UI 技能是 [`moxton-flutter-ui`](.agents/skills/moxton-flutter-ui/SKILL.md)。

凡在以下范围编写、重构或调整页面、组件、弹窗、图表及 PDF／长图导出排版，必须先读取并激活该技能，严格遵守其设计规则与视觉自检流程：

- `apps/ranch_app/`
- `packages/ranch_ui/`
- `packages/ranch_features/`
- `packages/plugin_wool_analyzer/`
- 未来硬件插件包中的 UI 与导出代码。

开始 UI 工作前，还必须读取技能指定的三个设计事实源文件：

- `packages/ranch_ui/lib/src/moxton_theme.dart`
- `packages/ranch_ui/lib/src/moxton_components.dart`
- `packages/ranch_ui/lib/ranch_ui.dart`

通用设计 Token 与基础组件统一维护在 `ranch_ui`；业务可见文案统一通过 `.arb` 国际化。UI 修改完成后，按技能要求执行静态分析、格式检查、相关测试及多状态截图自检，并如实报告验收结果。

## Web 元素与 Playwright E2E 强制规范

1. **所有关键按钮、表单输入框、下拉框、弹窗提交按钮和表格行都必须设置稳定的英文 `data-testid`**，例如 `data-testid="task-create-btn"`、`data-testid="task-assignee-select"`。
2. **Playwright E2E 的点击和选择操作只能使用 `page.getByTestId(...)` 定位元素，禁止使用中英文可见文案定位。** 断言失败时，立即打印相关接口的 HTTP 状态码和页面可见的错误提示，禁止猜测并更换选择器重试。
3. **断言口径与现行代码同源**：E2E 断言涉及的单位、枚举与模板编码必须以现行代码常量和活文档为准，禁止沿用过期历史验收文档中的旧口径。

## 文档与执行环境

- 文档默认使用中文，代码标识符、命令、API 字段与第三方专有名词可保留英文。
- Windows 命令默认使用 PowerShell 7（`C:\Program Files\PowerShell\7\pwsh.exe`）。
