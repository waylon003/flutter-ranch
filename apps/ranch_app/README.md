# Moxton Ranch 移动端

## 地图与牧场协作

- 首页与地图在身份恢复后按账号和牧场合并刷新。云端返回 401 时，点击「去登录」即可用当前账号重新登录。已缓存的邮箱可编辑，密码框自动获得焦点。断网、请求超时和登录失效时保留本机数据与待同步记录。重连、回到前台或手动重试均可更新。排查可在设备日志中筛选 `map_refresh`，按 `stage`、`code` 判断接口、解析或本机缓存错误。
- 任务中心按 `task:read` 缓存本牧场模板。`task:admin` 可在线保存、编辑、删除模板。新建任务和分区派单可离线套用缓存模板，任务提交仍需联网。模板只保留名称、标题、分类、作业代码、默认目标类型、数量单位、天气敏感和备注。套用时保留地图所选分区，普通任务切换类型会清空原目标。
- 牧场成员页按 `effective_perms` 展示授权。牧场主可管理管理员、操作员和只读成员，管理员仅可管理操作员与只读成员。修改时仅提交与角色预设不同的 `module_perms`，恢复预设提交 `null`。邀请、权限调整、撤销和移除均需联网。过期重邀须重新输入完整邮箱，先撤销旧邀请再发新邀请。
- Release 构建需显式传入 `--dart-define=CLOUD_API_ORIGIN=https://ranchadmin.moxton.ai`，按部署环境替换 HTTPS 域名。未配置时默认地址不可用。

## 现场标点与转场完工

对应后端 `249646a` 和迁移 `000023`。本机 Drift 数据库升级到第 7 版，保留原有现场队列，新增 `map_pin` 类型。

- 地图按账号和牧场缓存 `GET /ranches/{ranchId}/zones/map-summary`，键为 `zone-map-summary:{ranchId}`。快照保留 `pins`、`pending_transfer_tasks` 及分区的 `target_dse_per_ha`、`last_grazed_at`、`zone_withholding_until`。
- 卫星图和离线轮廓默认显示危险隐患和禁区。在图层中可同时开关牧门与饮水点。从转场任务点「查看地图点位」时临时显示全部四类，返回后保留之前的图层选择。
- 具备 `asset:operate` 的成员拖动地图对准准星，点「标点」，选择类型和名称，按需填写备注。坐标取地图中心。创建请求向 `/ranches/{ranchId}/map-pins` 提交 `pin_type`、`name`、`notes`、`lat`、`lng`。对 `ACTIVE` 的 `HAZARD` 或 `EXCLUSION` 点「标记已解除」，向同一路径下的 `/{pinId}` 发送 `PATCH {"status":"RESOLVED"}`。两种操作均先更新本机快照并入队。离线创建后立即解除时，先取得服务器点位 ID，再发送解除请求。
- 首页及分区畜群卡片显示待转场目的地。任务目标为 `FLOCK` 且有 `to_zone_id` 时，开始任务后点按或滑动完工。默认按账面头数确认，也可输入实测头数或选择本牧场有效 AI 计数仪的近期会话。会话列表按开始时间排序，最多缓存 20 条，不把无计数的采集会话当作零头。差异必须注明原因。缺少账面头数时先联网核实。
- 计数仪绑定不限制手动填报。已在其他端关联计数会话的任务，后端以会话头数为准，需确认该头数或另选会话。选择新会话后，队列先向 `/ranches/{ranchId}/tasks/{taskId}/apply-camera-count` 提交设备 ID 和会话 ID（`source_ref_id`、`source_ref_key`），收到回执后再向 `/complete` 提交 `actual_qty` 和 `notes`。手动完工直接提交后一步。后端原子写入转场、存栏与任务结果，App 收到回执后刷新地图和畜群，不额外创建异动。

在 `apps/ranch_app/` 下运行 `flutter test integration_test/field_transfer_test.dart -d <模拟器ID>` 可使用本机内存数据库与模拟接口验证中英文 1.3 倍字号。已配置地图密钥时，追加 `--dart-define=RANCH_NATIVE_MAP=true` 核对原生地图标记。

## 本地验收启动

开发牧场入口只在 Debug 构建且显式指定 `ALLOW_DEV_RANCH_BOOTSTRAP=true` 时开启。它使用隔离的 `development-local-account / development-ranch` Drift 命名空间，不伪造云端登录 Token；Release 构建即使带相同 define 也不会跳过登录守卫。

```powershell
cd apps/ranch_app
flutter run --dart-define=ALLOW_DEV_RANCH_BOOTSTRAP=true
```

运行 `python -m tools.board_simulator.server` 后，用「牧场 → 同步测毛仪」扫描仿真器的 `lan_qr.png`；Android AVD 扫描 `avd_qr.png`。V2515A 真机须与开发电脑连接同一局域网。完整仿真器说明见 [tools/board_simulator/README.md](../../tools/board_simulator/README.md)。

## 第 3 步真机与 AVD 验收

从仓库根目录的 PowerShell 7 启动仿真器，保持终端运行：

```powershell
python -m tools.board_simulator.server
```

另开终端选择手机或 AVD 设备 ID，并运行开发构建：

```powershell
flutter devices
Set-Location apps/ranch_app
$deviceId = Read-Host '输入 flutter devices 显示的设备 ID'
flutter run -d $deviceId --dart-define=ALLOW_DEV_RANCH_BOOTSTRAP=true
```

也可从仓库根目录安装已构建 APK：

```powershell
$ranchAdb = "$env:LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe"
& $ranchAdb devices -l
$deviceId = Read-Host '输入 adb devices 显示的设备 ID'
& $ranchAdb -s $deviceId install -r apps/ranch_app/build/app/outputs/flutter-apk/app-debug.apk
```

V2515A 开启 USB 调试并授权电脑，连接与电脑相同的 Wi-Fi，扫描 `tools/board_simulator/output/lan_qr.png`。多网卡用 `--lan-ip` 指定手机可达地址；Windows 防火墙允许专用网络 Python TCP 8080。二维码启动后 10 分钟到期，过期需重启仿真器生成新码。

AVD 使用 `avd_qr.png`，地址为 `10.0.2.2:8080`。相机须能实际看到二维码：可配置电脑摄像头，或在模拟器扩展控制的虚拟场景图片中加载二维码并将虚拟镜头移到对应海报；默认房间画面不保证正对海报。

验收顺序：

1. 切换三 Tab 和中英文；扫码导入后应为 **5 条检测、3 个去重耳标、1 台设备**，待设备 ACK 为 0，待上云为 5。
2. 按批次、耳标、设备筛选；两个批次分别 2/3 条，多次检测仍保留，耳标前导零不丢失。
3. 检查原始 `μm`、`cv%`、31/256 档直方图；256 档按 2 μm 步长显示，批次合并标为“基于分箱估算”。
4. 单次详情点击“查看设备图片”，按需下载预览/原图；未下载图片也可导出，并明确显示缺图提示。
5. 关闭网络后查看并分享 PDF/长图；恢复网络勾选“重导已传记录”，总数仍为 5。
6. 断网或结束进程后重试；已落库记录保留，待 ACK 可继续。热点入网和系统设置往返需在能提供真实热点的环境另行验收。

本次验证覆盖范围见 [第 3 步交付记录](../../docs/step-3-handoff.md)。实机验收通过前不进入第 4 步。

## 全仓检查

```powershell
dart run melos run format:all
dart run melos run analyze:all
dart run melos run test:all --no-select
```
