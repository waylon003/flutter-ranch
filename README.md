# Moxton Ranch 重构工作区

这是 `moxton-Ranch` 的独立重构工作目录。旧项目 `E:/moxton-Ranch` 只作为行为和已验证设备链路的只读基线；后续 Flutter 新代码、设计规格和实施计划均放在本目录。

## 当前内容

- `docs/参考分析-米家页面展示与交互逻辑.md`：米家 APK 页面展示与交互逻辑分析。
- `docs/项目结构与业务拆解.md`：现有 `moxton-Ranch` 项目结构、页面、业务、设备链路、状态和 Android 交付拆解。
- `docs/01-v1-product-spec.md`：测毛仪 v1 产品范围、页面与验收规格。
- `docs/02-flutter-monorepo-arch.md`：Flutter Monorepo、设备插件和原生能力架构。
- `docs/03-backend-openapi-and-sync.yaml`：共用后端 OpenAPI 3.1 与测毛仪局域网同步契约。

## 当前阶段

第 1 步工程骨架、第 1.5 步 Shorebird 基线、第 2 步核心基础设施和第 3 步端侧本地闭环已落地。当前等待 V2505A 真机扫码及热点入网验收；Go 云端业务接口、在线卫星地图编辑和真实固件联调属于第 4 步。

## 初始化与校验

- 后端：`cd backend; go test ./...; go run ./cmd/api`，健康检查：`GET /healthz`。
- Flutter：`melos bootstrap; flutter analyze; flutter test apps/ranch_app`。
- 客户端开发验收：`cd apps/ranch_app; flutter run --dart-define=ALLOW_DEV_RANCH_BOOTSTRAP=true`。此入口仅在 Debug 构建启用。
- 测毛仪仿真器：`python -m tools.board_simulator.server`，详见 `tools/board_simulator/README.md`。
- 契约：`python -m pip install -r tools/requirements-contract.txt; python -m unittest discover -s tools/tests -v; python -m tools.contract_validation`。
- Monorepo 包：`apps/ranch_app` 与 `packages/{ranch_core,ranch_device_api,ranch_data,ranch_ui,ranch_features,plugin_wool_analyzer}`。

## 当前骨架

- Go API 位于 `backend/`，四个领域目录已建立；`GET /healthz` 是 OpenAPI 中定义的进程存活检查，不代表数据库或对象存储已就绪。
- `03-backend-openapi-and-sync.yaml` 是 API 与同步契约唯一来源；Python 校验器检查 OpenAPI、整数板端 `batch_id`、精简 ACK、分箱不变量及三份文档的一致性。
- Android 与 iOS 工程目录已生成。Windows 本机可构建 Android；iOS 构建需 macOS/Xcode。
- 测试 Release 包优先从环境变量或本地忽略文件 `apps/ranch_app/android/key.properties` 读取测试签名；未设置时使用本机 Android debug key。正式 keystore 和密码不得提交进 Git。

## 第 1.5 步验收记录

- Shorebird Android Release `0.1.0+1` 与 patch 1 已发布；Android 16（API 36）AVD 经本机 Clash Verge 代理成功下载补丁，并在下次启动后显示补丁版本文案，验证 Shorebird 热更新链路可用。
- 国内 5G 蜂窝网络关闭 Wi-Fi、无系统代理/VPN 设置时，Shorebird 更新检查无法连接 API，补丁未下载。第 2 步必须加入自建静态/后端版本检查及 Android APK 升级兜底；模拟器代理验证不替代蜂窝直连验收。
- MuMu Android 12 已启动并安装 Release 包；未将其作为热更新通过依据。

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
