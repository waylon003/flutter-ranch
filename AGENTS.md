# 项目协作规范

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

## 文档与执行环境

- 文档默认使用中文，代码标识符、命令、API 字段与第三方专有名词可保留英文。
- Windows 命令默认使用 PowerShell 7（`C:\Program Files\PowerShell\7\pwsh.exe`）。
