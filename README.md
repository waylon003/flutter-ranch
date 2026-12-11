# Moxton Ranch 重构工作区

这是 `moxton-Ranch` 的独立重构工作目录。旧项目 `E:/moxton-Ranch` 只作为行为和已验证设备链路的只读基线；后续 Flutter 新代码、设计规格和实施计划均放在本目录。

## 当前内容

- `docs/参考分析-米家页面展示与交互逻辑.md`：米家 APK 页面展示与交互逻辑分析。
- `docs/项目结构与业务拆解.md`：现有 `moxton-Ranch` 项目结构、页面、业务、设备链路、状态和 Android 交付拆解。
- `docs/01-v1-product-spec.md`：测毛仪 v1 产品范围、页面与验收规格。
- `docs/02-flutter-monorepo-arch.md`：Flutter Monorepo、设备插件和原生能力架构。
- `docs/03-backend-openapi-and-sync.yaml`：共用后端 OpenAPI 3.1 与测毛仪局域网同步契约。

## 当前阶段

已完成 v1 产品、客户端架构与后端/设备同步契约定稿，并创建第 1 步工程空壳：Go + Gin 后端、Flutter/Melos workspace 六个包与 Android/iOS 宿主。当前只有 `/healthz` 与契约校验，无业务实现；第 1.5 步原生构建和 Shorebird 链路尚未开始。旧项目保持只读。

## 初始化与校验

- 后端：`cd backend; go test ./...; go run ./cmd/api`，健康检查：`GET /healthz`。
- Flutter：`melos bootstrap; flutter analyze; flutter test apps/ranch_app`。
- 契约：`python -m pip install -r tools/requirements-contract.txt; python -m unittest discover -s tools/tests -v; python -m tools.contract_validation`。
- Monorepo 包：`apps/ranch_app` 与 `packages/{ranch_core,ranch_device_api,ranch_data,ranch_ui,ranch_features,plugin_wool_analyzer}`。

## 当前骨架

- Go API 位于 `backend/`，四个领域目录已建立；`GET /healthz` 是 OpenAPI 中定义的进程存活检查，不代表数据库或对象存储已就绪。
- `03-backend-openapi-and-sync.yaml` 是 API 与同步契约唯一来源；Python 校验器检查 OpenAPI、整数板端 `batch_id`、精简 ACK、分箱不变量及三份文档的一致性。
- Android 与 iOS 工程目录已生成。Windows 本机可验证 Android 工程后续出包；iOS 构建需 macOS/Xcode，留到第 1.5 步确认。

## 基线项目

- 旧项目：`E:/moxton-Ranch`
- 当前分支：`master`
- 维护重点：Android 真机和 Android 离线打包链路
- 新后端：Go + Gin + PostgreSQL，对 PC 牧小童管理系统和 Flutter App 提供统一多租户 API
- 测毛仪：结构化记录与两种分辨率直方图先落本地 SQLite，再 ACK 板端；显微原图按需读取并独立上传

## 约束

- 不把旧项目未提交修改覆盖或回滚。
- 不把 iOS 分支代码合入 Android 基线。
- 不使用已废弃的 `KJ-VLC` 作为新播放器 fallback。
- 不用 App 层 fallback 掩盖设备固件问题。
- 新项目先做架构与设计规格，用户批准后再进入实施计划和代码实现。
