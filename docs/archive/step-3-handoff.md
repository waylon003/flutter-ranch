# 第 3 步交付与验收记录

更新时间：2026-12-13。客户端实现、自动化验证和 Android 构建已完成，等待用户真机体验验收；未进入第 4 步。

## Git 状态

第 2 步基线仍为 `e11948a feat: complete step 2 core infra, drift db and pg migrations`。第 3 步实现和本次修复保留在工作区，尚未提交。只读审查子代理已关闭。

## 本次修复

- 首次导入后提供按需图片入口，获取 manifest 后优先下载预览；已有图片按钮下载所选变体。
- 仿真器把投递状态与检测正文分开保存，带 `payload_sha256` 的 ACK 重试和已传重导保持幂等。
- 合法热点码没有 SSID 时仍可进入系统设置兜底，不猜测密码。
- 板端清理图片后保留已校验的本机图片索引、摘要和下载状态。
- 工作台落库异常后恢复可重试错误态；修复公共错误态在滚动容器中的无界高度异常。
- 详情页退出不再关闭共享设备会话，单次报告导出复用缓存图片读取流程。
- 长图使用内嵌中文字体，缺图提示保留在画布内，图片高度限制在卡片内；导出补充设备、批次、原始时间和时间未校准提示。
- 直方图横轴按物理步长显示并稀疏标注，修复 Android 上 256 个标签堆叠；零计数不再画成非零柱。
- 扫码提示避开系统导航栏；忽略本机构建产生的 `.kotlin` 缓存。

## 验证结果

| 检查 | 本次结果 |
| --- | --- |
| `python tools/contract_validation.py` | 通过 |
| `python -m unittest discover -s tools -v` | 22 项通过，其中仿真器 14 项 |
| `go test ./... -count=1` | 通过，已载入用户级 `TEST_DATABASE_URL` |
| PostgreSQL 迁移集成测试 | `TestMigrationsKeepNineTablesAndEnforceTenantConstraints` 实际执行通过，非跳过 |
| `dart run melos run format:all` | 通过 |
| `dart run melos run analyze:all` | 7 包通过 |
| `dart run melos run test:all --no-select` | 6 个含测试包，共 42 项通过；`ranch_features` 由宿主测试覆盖 |
| 宿主开启开发 define 的测试 | 额外 3 项通过 |
| 真实 HTTP 联调 | Flutter 服务访问 Python 8080 仿真器：5 条记录、3 个去重耳标、重复 UUID、ACK、重导、照片长度/摘要和断开设备后的 PDF/长图导出通过 |
| 大报告离线导出 | 100 条记录 PDF、31 条记录长图分张测试通过 |
| Android Debug APK | 三 ABI 构建通过，在 `Small_Phone` AVD 安装启动 |
| Release 开发入口守卫 | AVD 冷启动验证：即使传入 `ALLOW_DEV_RANCH_BOOTSTRAP=true`，仍显示登录入口 |
| 导出视觉检查 | 中英文 PDF、中文长图已渲染检查 |
| Android 界面检查 | 720×1280、DPR 2、浅色：中英切换、三 Tab、空态、本地摘要、报告、直方图、相机权限/预览及 PDF/长图系统分享面板 |

真实 HTTP 联调使用临时测试脚本调用生产服务代码。为检查 Android 报告和分享，把该次同步生成的 SQLite 测试数据放入自建 AVD 的开发命名空间；这不等于已完成 AVD 相机扫码端到端验收。未向联系人发送文件。

新增回归先复现失败再通过：摘要 ACK 幂等、缓存保留、缺 SSID 热点码、首次取图入口、存储失败重试、缺图提示像素及稀疏横轴标签。

## 构建与本机说明

- 安装包：`apps/ranch_app/build/app/outputs/flutter-apk/app-debug.apk`，包含显式开发牧场开关。
- Debug APK SHA-256：`6B57A74A9EE060FFBF63108AB327DD0E8BA03EF1D54AB045ABDEA4B4335D2944`。
- Release 包仅用于本机守卫验证，不是商店发布包。
- Google Maven 大文件下载超时后，使用 Git 忽略的 `.dart_tool/step3-mirror.init.gradle` 临时切换镜像完成构建；抽查 AGP 7.3.0 JAR 的镜像 SHA-1 与官方一致。仓库 Maven 配置未修改。
- Gradle 有第三方插件的弃用/namespace 提示；Kotlin 跨盘缓存异常自动回退编译后成功。Python 有既有 `RequestsDependencyWarning`，测试通过。
- Context7 查询网络失败；需要的新 API 以已安装 Flutter/库源码核对。
- 日志及截图在 `.dart_tool/step3-*`；导出样例在 `packages/plugin_wool_analyzer/build/test_exports/`，均由 Git 忽略。
- 本轮启动的临时 HTTP 仿真进程和无窗口 AVD 已关闭，临时令牌文件已移除；验收时请按说明重新启动，生成有效新二维码。
- 用户级 `TEST_DATABASE_URL` 已存在；会话未继承时用 `[Environment]::GetEnvironmentVariable('TEST_DATABASE_URL', 'User')` 载入，不在记录中保存凭据。

## 尚需用户验收

命令和检查清单见 [移动端验收说明](../apps/ranch_app/README.md) 和 [仿真器说明](../tools/board_simulator/README.md)。

1. V2515A 真机或 AVD 相机扫描新二维码并导入。本次 V2515A 未连接；AVD 相机已启动，但虚拟场景未完成二维码识别。
2. 真实热点入网、取消、返回 App 后验证设备并续传；仿真器不创建热点。
3. 真机进程被杀/网络中断恢复及系统分享目标体验。
4. iOS/macOS 原生构建与权限验收须在 macOS/Xcode 上执行，本机为 Windows。
5. 平板、深色模式和系统大字体的完整视觉矩阵未覆盖。

Android 允许板端 HTTP；设备请求层限定私有 IPv4:8080、禁止跨源跳转和云端 Token 混用。仿真器样例不代表真实测毛仪标定或固件量产行为。

用户实机验收通过后，才进入第 4 步：Go 云端业务接口、卫星地图与真实板端固件对齐。
