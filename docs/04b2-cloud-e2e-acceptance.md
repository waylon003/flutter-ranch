# 4B-2 端云联调与验收

日期：2026-12-14。实施分支：`codex/4b2-cloud-integration`，基线 `c7239d0`。本轮不修改 `rv1126b_device_suite`。

## 已落地内容

- 默认使用真实 Splash、会话恢复、登录与牧场引导；开发本机身份仅在 Debug 显式启用 `ALLOW_DEV_RANCH_BOOTSTRAP=true` 时存在，没有默认演示检测数据。
- 认证、密码重置、法律协议缓存、资料与登录标识变更、反馈直传、版本检查、牧场及成员管理接入共用 Go API。四角色约束同时覆盖 UI 与后端。
- 刷新单飞并轮换，401 最多重放一次；失效保留本机数据。退出先冻结账号写入并等待既有事务，再检查所有该账号牧场的未备份内容；旧导入或图片下载通过账号操作代次永久失效，不能在退出后补写。
- `google_maps_flutter` 原生卫星图和 Polygon、命名分区、在线绘制/编辑、单外环几何检查、乐观锁、隔离草稿与离开确认已接入。缺 Key 或断网使用 Flutter 缓存轮廓，明确标注“离线轮廓，非卫星底图”。
- 独立 `claim_proof` 安全存储、云端设备确认、规范批次归一、逐条幂等上云、持久冲突证据、暂停任务显式重试、图片签名 PUT/确认/校验下载已接入。
- 报告按 `record_id` 合并本机及云记录，保留云批次名称、羊群、耳标与设备筛选，区分入云时间和测量时间。未知测量时间不会伪造成入云时间；冲突不会混入另一设备的批次或图片。
- 沿用 Moxton 深色与品牌橙；本次触及的历史插件、首页、登录组件和导出文案已迁入中英 ARB。

## 实测与检查

| 项目 | 结果 |
| --- | --- |
| 真实 PostgreSQL + Go API + 独立 S3 测试服务 + 板端 HTTP | 9 项闭环通过；5 条检测、幂等、两类冲突、图片上传/确认/下载、邀请与 viewer 403、刷新轮换、重置密码均实测 |
| Android API 36 AVD | 实际 Flutter 集成测试通过：登录、牧场恢复、板端导入及 ACK、规范批次/记录上云、报告合并、原图直传与跨云下载 SHA-256 校验 |
| Melos 全包 Flutter 测试 | 116 项通过：plugin 29、app 9、core 20、data 19、device API 1、features 33、UI 5 |
| `go test -count=1 ./...` | 通过；显式设置 `TEST_DATABASE_URL`，业务集成测试连接真实 PostgreSQL |
| 板端仿真器 / 三份契约测试 | 18 + 8 项通过；OpenAPI 校验通过 |
| Melos 全包 `flutter analyze --no-pub` | 7 包均无问题 |
| `dart format --output=none --set-exit-if-changed` | 75 个 Dart 文件，0 个变动；使用 `rg --files` 排除生成构建目录 |
| Android Release | `flutter build apk --release` 通过，约 90 MB；AVD 清理本轮测试账号缓存后冷启动进入真实登录页 |
| 最终审查 | 身份、地图、云同步专项与整体审查通过，发现的问题均已修复并补充回归 |
| Android Google Maps 真实 Key 补验 | 通过；Google Play API 36 AVD 经 Clash Verge `127.0.0.1:7897` 代理，实际显示卫星瓦片与橙色 Polygon，截图已人工核对 |

关键回归覆盖账号慢响应隔离、安全存储慢写期间旧刷新成功/失败、重复退出、退出后晚到图片/导入、claim 证明隔离、无 Bearer 对象直传、蜂窝取消、冲突停止重试、云批次重名、草稿恢复失败、分区缓存外键和离线切换。

本机实测使用独立 PostgreSQL `:15432`、云端 `:18080`、S3 `:19000`、板端 `:8080`。S3 测试服务为 `backend/cmd/dev-s3`，对象保存在进程内存中。它验证真实 S3 HTTP/预签名请求与服务端对象校验，未冒充 MinIO 或生产对象存储。后端本来已经支持 `HTTP_ADDR`，保留默认 `:8080`。

实际截图与机器结果位于 `docs/verification/4b2/avd-reports.png`、`avd-release-signin.png`、`avd-result.json`。后一次 AVD 驱动还实测提交真实 Ed25519 证明，结果为 `claimConfirmed=true`、`photoVerified=true`、5 条记录及 0 条待 ACK。Release 截图使用默认占位云域名，所以显示网络不可达；它仅验证默认启动与缺配置降级，不代表生产云已部署。

最终重跑曾因 C 盘空间不足使 Dart 编译失败；本轮生成的 Android 构建缓存移到 E 盘忽略目录后，使用 E 盘 `TEMP/TMP` 完整重跑通过。未删除业务数据。Release 在集成测试之后使用普通 `flutter build apk --release` 重新生成平台注册文件，排除了仅开发依赖的测试插件。构建仅有 Flutter 主题引用 Cupertino 图标字体的现有字体裁剪提示，无编译错误。

本次联调启停脚本也已在另一独立 PostgreSQL 测试库实跑，9 项 HTTP 闭环再次通过；验证码限流按服务器 `Retry-After` 等待，不修改后端限流规则。完成时已停止本轮云/S3/板端进程、独立 PostgreSQL `:15432` 和新建 AVD；没有停止原有系统 PostgreSQL `:5432`、原模拟器或连接手机。

## 在本机重跑

使用 PowerShell 7，先准备独立 PostgreSQL 测试库，执行工作区依赖安装。测试库连接字符串由本机提供，不写进 Git。

```powershell
New-Item -ItemType Directory -Force 'E:/本机测试临时目录' | Out-Null
$env:TEMP = 'E:/本机测试临时目录'
$env:TMP = $env:TEMP
flutter pub get
python -m pip install -r tools/board_simulator/requirements.txt -r tools/requirements-contract.txt
pwsh -File tools/start_cloud_lab.ps1 -DatabaseUrl 'postgres://测试用户@127.0.0.1:15432/独立测试库?sslmode=disable'
$labRoot = Join-Path (Get-Location) '.local/4b2'
python -m tools.cloud_e2e --code-log "$labRoot/cloud-api.out.log" --board-codes "$labRoot/board/connection-codes.json" --claim-key "$labRoot/device.claim.key" --output "$labRoot/e2e"
```

该 HTTP 验证创建独立测试账号/牧场并保存本机测试配置。重新执行会轮换已有测试会话，设备仍属于同一测试牧场；不要把固定仿真设备迁到另一个牧场。测试 S3 重启后对象会消失，重新执行图片上传即可恢复测试内容。

```powershell
$adbPath = Join-Path $env:LOCALAPPDATA 'Android/Sdk/platform-tools/adb.exe'
& $adbPath devices -l
$deviceSerial = '填入本次 AVD 的序列号'
& $adbPath -s $deviceSerial reverse tcp:18080 tcp:18080
& $adbPath -s $deviceSerial reverse tcp:19000 tcp:19000
$env:NO_PROXY = '127.0.0.1,localhost,::1,10.0.2.2'
Push-Location apps/ranch_app
flutter drive --no-pub --driver=test_driver/cloud_driver.dart --target=integration_test/cloud_flow_test.dart -d $deviceSerial --dart-define-from-file=../../.local/4b2/e2e/app-defines.json
Pop-Location
```

`claim_proof` 有效期最多 5 分钟。超过窗口时，重新生成证明并仅更新本机配置，再启动测试：

```powershell
$testSession = Get-Content "$labRoot/e2e/session.json" -Raw | ConvertFrom-Json
$testContext = Get-Content "$labRoot/e2e/context.json" -Raw | ConvertFrom-Json
python -m tools.board_simulator.claim --key-file "$labRoot/device.claim.key" --output $labRoot --user-id $testSession.user.id --ranch-id $testContext.ranch_id
$testDefines = Get-Content "$labRoot/e2e/app-defines.json" -Raw | ConvertFrom-Json
$testDefines | Add-Member -NotePropertyName E2E_CLAIM_PROOF -NotePropertyValue (Get-Content "$labRoot/claim-proof.txt" -Raw) -Force
$testDefines | ConvertTo-Json | Set-Content "$labRoot/e2e/app-defines.json"
```

测试配置含本机测试密码和短时证明，位于忽略目录。开发验证码在本机 `cloud-api.out.log`；二维码位于 `board/lan_qr.png` 和 `board/avd_qr.png`。仿真器默认 QR 有效期 600 秒，联调脚本显式使用 3600 秒；量产协议默认值没有改变。

完成后执行 `pwsh -File tools/stop_cloud_lab.ps1`，它只停止本脚本登记且进程身份匹配的服务，不删除数据或停止系统 PostgreSQL。

## V2515A 端云操作步骤

本轮实际自动化设备为 API 36 AVD。当前 USB 连接手机被系统识别为 **V2505A**，未将它作为 V2515A 实测证据。

1. 在 V2515A 开启 USB 调试并确认电脑授权，用 `adb devices -l` 取得实际序列号。将上面的 `$deviceSerial` 改成该值，并设置 `18080` 和 `19000` 两个 reverse。这样云 API 和 S3 签名地址均可使用手机 `127.0.0.1`。
2. 电脑和手机连接同一个局域网，板端仿真器保持 `:8080`。扫码使用 **LAN 二维码**；AVD 的 `10.0.2.2` 不适用于真机。手机访问的是电脑真实私网地址，不能使用 loopback 作为设备同步码。
3. 从 `apps/ranch_app` 执行 `flutter run -d $deviceSerial --dart-define=ALLOW_DEV_CLOUD_HTTP=true --dart-define=CLOUD_API_ORIGIN=http://127.0.0.1:18080`。不要启用 `ALLOW_DEV_RANCH_BOOTSTRAP`，从真实 Splash 进入登录。
4. 用本机测试配置中的账号密码登录，勾选真实协议并进入测试牧场。也可用新邮箱/澳洲本地手机号取得开发验证码后创建账号、创建牧场或接受邀请。
5. 扫 LAN 码导入，核对“已存本机”“设备 ACK”“待/已上云”分别变化。先断开云端路由再导入，恢复路由后应继续上传，记录不能因 401 或退出尝试消失。
6. 首页长按设备卡片，以 owner/admin 进入管理。首次认领时用当前账号 ID、牧场 ID 生成新的 Ed25519 证明，粘贴 `claim-proof.txt`；不能填写 SN 或 QR token。之后测试改名、分区和停用。operator 只能导入；viewer 只能查看报告和导出。
7. 在设备工作台打开记录，按需下载原图，再点“备份本机图片”。蜂窝/计费网络必须显示字节数并确认；取消后图片保留且不上传。另一授权账号在报告详情下载已备份图片，校验失败不得缓存为成功。
8. 在分区管理先只填名称创建，再配 Key 联网绘制边界；试验自交拒绝、未提交离开保留、旧版本 409。断网后只显示标明来源的轮廓与设备列表，保存按钮禁用。
9. 产生未上云记录或未备份原图后尝试退出/注销，必须被数量与大小提示拦截。完成备份后退出，另一账号不能看到前一账号的本机记录；再次登录原账号可继续访问自己的缓存。

## 地图与发布配置

Android 读取未入库 `android/local.properties` 的 `GOOGLE_MAPS_API_KEY`、构建环境变量或同名 `--dart-define`，经 Gradle placeholder 写入原生 manifest。iOS 使用 `ios/Flutter/MapsSecrets.xcconfig`，参考 `MapsSecrets.example.xcconfig`；真实 Key 不写进源码。SDK 限制在对应 Android 包名/签名或 iOS bundle 下配置。

初次验收时未提供真实 Key，验证了缺 Key 降级。补入本机 Key 后，已在带 Google Play 服务的 API 36 AVD 实测显示卫星瓦片和 Polygon，截图为 `docs/verification/4b2/android-satellite.png`，集成结果为 `android-maps-result.json`。该集成测试使用隔离分区夹具并直接验证地图组件，不代表新建了真实牧场或替代后端在线探测；卫星瓦片是否显示由截图人工核对，不能只依据 Widget 创建成功判断。

原 `Large_Phone_API36` 是 AOSP 镜像，不包含 Google Play 服务，不能用它验证原生 Google Maps。补验使用 `Moxton_Maps_API36`，系统镜像为 `system-images;android-36;google_apis_playstore;x86_64`。Clash Verge 的实际 HTTP/Mixed 监听端口为 `7897`，通过模拟器启动参数配置代理，未修改全局代理或订阅规则。后续可这样启动：

```powershell
$emulatorPath = Join-Path $env:LOCALAPPDATA 'Android/Sdk/emulator/emulator.exe'
& $emulatorPath -avd Moxton_Maps_API36 -http-proxy http://127.0.0.1:7897
```

复现地图组件验证时，使用当前 AVD 序列号并从 `apps/ranch_app` 执行：

```powershell
$env:NO_PROXY = '127.0.0.1,localhost,::1,10.0.2.2'
flutter drive --no-pub --driver=test_driver/maps_driver.dart --target=integration_test/maps_sdk_test.dart -d $deviceSerial
```

可交互验收使用有窗口的 `Android Emulator - Moxton_Maps_API36:5560`，不要加 `-no-window`。自动化 `flutter drive` 结束后会退出测试应用，截图成功不代表应用仍停留在地图页。需要手动验收时，应运行正式入口 `lib/main.dart`，恢复真实联调账号并保持本机后端运行。

更新后的 Google 地图服务还需要 Android 系统代理。采用 ADB 转发直接连接电脑 Clash，避免只依赖模拟器网络层的启动代理：

```powershell
& $adbPath -s $deviceSerial reverse tcp:7897 tcp:7897
& $adbPath -s $deviceSerial shell settings put global http_proxy 127.0.0.1:7897
```

这两个设置已在可见 AVD 上实测，正式牧场首页成功显示卫星影像和分区。另修复了联网探测：`/system/app-version` 返回 `APP_VERSION_UNAVAILABLE` 等 HTTP 错误时，仍说明云端连接成功；不能把版本发布配置错误当作断网。网络连接失败、超时和重定向仍进入离线轮廓，新增两项回归覆盖此区别。

iOS Key 已在本机 `MapsSecrets.xcconfig` 中配置，格式、Git 忽略、Debug/Release 到 Info.plist 的引用均已核对。iOS 最低版本为 14；本机为 Windows，iOS 原生编译与卫星显示仍需 macOS/Xcode 和 iPhone 验证。

Google Maps 和其他原生依赖变化需发布新的基础包。Release/Shorebird 默认仍走真实认证，开发 bootstrap 和本机明文云 HTTP 仅在 Debug 显式开启时有效。
