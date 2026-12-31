# 第 4B-1 步：Moxton 品牌视觉改造与验收

日期：2026-12-14。范围为现有 Flutter 界面、共享主题、品牌资源与视觉测试；本轮不接入 Go 云端业务或原生卫星地图，不提交 Git 基线。

## 视觉与组件

保留「牧场 / 报告 / 我的」三 Tab、现有路由守卫及开发引导。主题使用炭黑画布、分层深灰卡片、微对比描边与 Moxton 橙；普通图标不添加色块背景，Tab 图标 28dp，选中与按压背景透明。下拉使用线性 V 形箭头。

| 角色 | 色值 / 尺寸 |
| --- | --- |
| 画布 / 卡片 / 抬高表面 | `#101010` / `#1B1B1B` / `#242424` |
| 品牌橙 / 强调橙 | `#E98235` / `#F39A50` |
| 主 / 副 / 辅助文字 | `#F5F2EE` / `#B1ADA8` / `#9A9590` |
| 成功 / 警告 / 错误 | `#83C9A5` / `#F2C26B` / `#FF8278` |
| 常规图标 / 导航图标 / 主要操作图标 | 20 / 28 / 24dp |
| 正文 / 辅助正文 / 卡片标题 | 17 / 15 / 17dp |
| 按钮最小触控尺寸 | 48 × 48dp |

共享 `MoxtonCard`、`MoxtonSectionTitle`、`MoxtonStatusBadge`、`MoxtonAdaptiveHeader`、`MoxtonBrandMark` 与登录卡片位于 `ranch_ui`。标题与状态标记在窄屏或文字放大时改为上下排列；保持系统文字缩放，不拉伸文字。

首页读取既有账号/牧场范围的缓存分区、设备和检测摘要：原生绘制真实缓存 Polygon，明确标记「离线轮廓，非卫星底图」，无缓存时展示空状态。分区胶囊可筛选设备。顶部选择面板只展示当前本机牧场，其他授权牧场需要后续端云接入。

工作台保持原同步、重导、重试与取消回调，重排设备身份、连接状态、操作与结果层次。报告保留 31/256 档、物理区间与单位，调整柱色、网格、刻度、卡片与关键数值布局。「我的」页采用资料卡、分组菜单、语言与本机同步摘要；资料、成员、隐私和反馈的云端业务仍待后续连接。登录卡片只提供样式和宿主回调，不改变登录守卫。

## 验证结果

- 工作区 `flutter analyze` 通过；`dart format --set-exit-if-changed .` 通过。
- 6 个有测试的包合计 51 项通过；`ranch_features` 的页面由宿主布局测试覆盖。
- 新增 360 × 800dp、中英文、1.0 / 1.3 倍文字缩放的四页溢出检查；缓存轮廓、分区选择和牧场隔离检查通过。
- 文字与强调色在深灰卡片上、按钮文字在橙色上均通过 4.5:1 对比度检查；关闭状态开关的滑块已提高对比度。
- Android 12 / API 32，设备 `emulator-5558`，1080 × 2376px、440dpi，约 393 × 864dp，中文、默认字号。已安装运行并逐张检查首页、工作台、单次检测直方图和「我的」页面；另保存报告首页截图。未发现可见文字溢出、拉伸或裁切，Flutter 日志未发现布局溢出或未处理异常。
- 正常宿主开发包也已独立安装启动，确认进入真实本机数据的首页空状态，未自动写入演示记录；截图为 `development-home.png`。
- 离线 PDF 与长图样张已生成并查看长图，保留原有浅色纸张背景、深色文字与独立图表样式。没有修改导出核心。
- `git diff` 核对 `ranch_data`、`ranch_core`、`ranch_device_api`、同步服务、图片服务、分箱算法和 `report_export.dart` 均无改动。本轮没有编辑后端；最后检查出现了其他工作产生的 `backend/go.mod`、`backend/go.sum` 与 `backend/internal/server/phase1_routes_test.go` 变动，已保留原状，未作为本轮视觉交付内容。

## 安装包与截图

产物位于 `apps/ranch_app/build/visual_qa/`，属于本地构建产物，不纳入 Git。

| 文件 | 用途 |
| --- | --- |
| `moxton-development-debug.apk` | 正常宿主开发包，启用既有 `ALLOW_DEV_RANCH_BOOTSTRAP=true`，保留真实扫码同步流程，无自动注入演示检测 |
| `moxton-visual-review-debug.apk` | 视觉确认专用包，独立入口 `tool/moxton_visual_qa.dart`，使用内存中的演示记录与边界；首页扫码操作进入工作台预览，不用于真实设备同步 |
| `home.png` / `workbench.png` / `record.png` / `profile.png` | 四个关键页面的设备截图 |
| `reports.png` | 报告首页截图 |
| `offline-report.pdf` / `offline-report.png` | 离线导出样张 |
| `moxton-review.png` | 四页对照图 |

两个 APK 使用同一应用 ID，安装时相互覆盖。视觉包的数据只在内存中，不能把其中的演示连接状态或示例边界当成真实设备、牧场结果。

## 资源与后续边界

只读查看旧项目的 `src/uni.scss` 与静态图片目录。羊头 Logo 来源、授权边界与校验见 `packages/ranch_ui/assets/README.md`，未迁移不明来源 iconfont。

本轮按用户建议应用 [Unslop](https://heydamir.design/unslop) 的克制配色、对齐与图标检查方法；作者 Damir Sokolovsky（[@heydamir](https://x.com/heydamir)），CC BY 4.0。品牌方向及功能边界以本轮用户要求与三份基线文档为准。

Context7 当时返回网络错误，新增主题属性通过本机 Flutter SDK 的分析、构建与实际渲染验证。iOS 真机、TalkBack/VoiceOver 人工读屏及真实测毛仪固件联调不属于本次已完成的设备视觉验收。待用户真机确认视觉并确认 Git 基线后，再进入第 4A 与第 4B-2 步。
