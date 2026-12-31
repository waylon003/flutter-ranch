---
trigger: always_on
---

# Moxton Ranch Workspace Rules (Pointer)

执行本仓库任何开发、重构、测试或审查任务前，**必须先读取根目录的 [`AGENTS.md`](../../AGENTS.md)**，并严格遵守其中的全部约束，重点包括：

1. 遵守与 `Ling Next` 的系统边界及受保护本地文件清单。
2. 严禁编写上线前双字段兼容补丁，一律以 Go 后端与 SQL migration 为唯一规范字段源。
3. 禁止以 `docs/archive/` 或早期过期阶段文档作为现行验收依据（例如地图面积单位现行口径为澳新 `ha` / `ac`）。
4. 修改接口字段、枚举、单位、路由、权限、任务模板或部署方式时，必须在同一轮提交中同步更新对应活文档与 E2E 断言，并在收尾汇报中注明 `文档同步` 状态。
5. 涉及 Flutter UI 修改时，必须先激活 `.agents/skills/moxton-flutter-ui/SKILL.md` 并读取三个设计事实源文件。
