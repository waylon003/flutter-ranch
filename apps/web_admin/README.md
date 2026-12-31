# Moxton 牧场 Web 工作台

牧场主和成员使用 `/login`、`/ranch/*`，请求发往 `/api/v1`。牧场会话保存在当前标签页，界面支持中文和澳洲英语。旧书签 `/admin` 和 `/admin/*` 统一跳转到 `/ranch/overview`，未登录时进入 `/login`。

## 本地运行

使用 Node.js 22.12 或更高版本和 pnpm 10。在 `apps/web_admin/` 下执行以下命令。

```sh
pnpm install --frozen-lockfile
pnpm dev
```

浏览器打开 [本地登录页](http://localhost:5173/login)。Vite 默认将 `/api` 转发至 `http://127.0.0.1:8080`。可以在启动前设置环境变量 `MOXTON_API_ORIGIN` 指定其他本地 Go 服务。数据库、对象存储和验证码配置见[后端联调说明](../../backend/README.md)。

地点检索需要启用 Google Geocoding API。卫星地图读取本目录 `.env.local` 中的 `VITE_GOOGLE_MAPS_API_KEY`。修改后重启 Vite。该文件已被 Git 忽略。Vite 会把浏览器密钥编译进页面，请在 Google Cloud 将用途限制到 Maps JavaScript API 和实际使用的网站来源，开发域名包含 `http://localhost:5173/*`。不要填入服务端密钥。无密钥或卫星影像不可用时，可用坐标网格和手动输入经纬度编辑同一个分区。

生产构建使用同源相对路径。部署时将 `/api/` 转发到 Go，为前端路由提供 `index.html` 回退。私有媒体使用签名 URL 直接访问对象存储，桶的 CORS 配置需允许 Web 来源访问 GET、PUT 和相应预检请求。正式站点使用 HTTPS。

## 牧场工作台

顶部「外观与主题」可切换暗夜、浅色或跟随系统，选择四种预设强调色或输入 Hex 自定义颜色，并设置中性灰阶与圆角。选择预设会清除自定义色。偏好保存在当前浏览器，「恢复默认」会重置为暗夜曜石黑、品牌橙、中性灰（Zinc）和 8px 圆角。

| 入口 | 功能 |
| --- | --- |
| `/login` | 密码或验证码登录、忘记密码重置、阅读 Markdown 服务条款和隐私政策。登录后通过个人菜单修改名称、提交带图反馈或退出 |
| `/ranch/overview` | 切换、创建、编辑和删除空牧场，查看关键指标、近 30 天 UTC 测毛趋势、设备分布与最近 AI 计数场次 |
| `/ranch/zones` | 卫星图、混合图与网格切换，支持地址和坐标定位、边长标注、撤销与重做、顶点微调和自交提示。面积统一展示公顷（ha）和英亩（ac）。仅改名时保留边界。支持关键点位、动态载畜评估、立即转场、派发转场任务和 3D 全屏环绕 |
| `/ranch/devices` | 三类设备 SN 直绑、搜索、改名、移区、启停。重复绑定保留已有资料，只有零批次且零场次的设备能删除 |
| `/ranch/wool` | 批次按最近活动渐进加载，单羊记录默认倒序。支持按完整耳标和时间查询、31 档与 256 档聚焦直方图、显微照片灯箱。CSV 保留两组原始分箱。列表导出全部筛选结果，单次 PDF 包含两张图表，勾选附图后可自动获取预览图 |
| `/ranch/camera` | AI 计数归档，按设备浏览场次、查看本页有效计数和未采集场次、签名回放与下载。已解绑设备通过总览的 `camera_archives` 索引回读历史 |
| `/ranch/livestock` | 畜群资料、存栏、启停和恢复、耳标检索、单个和批量调群、查看本页未分群个体。遵循原接口，停用保留既有牲畜和历史，未增加物理删除接口 |
| `/ranch/tasks` | 九个内置模板与牧场自定义模板。驱虫、轮牧转场和日常巡查说明统一使用「畜群」。任务管理员可在任务抽屉或分区派单时保存、编辑、删除本牧场模板，每牧场最多 30 个。转场完工可确认账面头数、手填实测或关联 AI 计数场次 |
| `/ranch/enterprises` | 经营类别联动统计单位，资产或财务管理员可行内启停 |
| `/ranch/finance` | 预算、流水及财务科目。财务管理员可行内启停科目 |
| `/ranch/members` | 通过已注册邮箱或国际手机号邀请，查看脱敏标识，撤销邀请、改角色和移除。受邀者在顶部「我的邀请」接受 |

牧场主和管理员可维护分区、设备和畜群。管理员只能管理操作员与观察员。操作员可改批次名和查看私有媒体。观察员可以阅读业务数据，无法获取照片或视频签名。工作台按牧场时区显示业务时间。测毛筛选按牧场当地时间填写，前端换算为 RFC3339 UTC 请求。范围包含起点，不含终点。夏令时开始时跳过的时刻不可选，结束时重复的时刻取第一次。总览在可见时每分钟更新，切回标签页时刷新。其他页面可用顶部刷新读取最新数据。

更多表单预设、中英文标签、AUD 金额和岗位授权说明见[现行规范](../../docs/CURRENT_SPEC.md)。

## 验收

```sh
pnpm typecheck
pnpm lint
pnpm build
pnpm test
node src/ranch/__tests__/themeLivestock.e2e.mjs
node src/ranch/__tests__/taskTemplates.e2e.mjs
node src/ranch/__tests__/mapWeather.e2e.mjs
pnpm e2e
```

三个独立的 `.e2e.mjs` 用例使用本机 Chrome 和模拟接口。完整的 `pnpm e2e` 验收还需要 Go、带 `libx264` 或 Windows `h264_mf` 编码器的 FFmpeg，以及环境变量 `TEST_DATABASE_URL` 指向独立 PostgreSQL 测试库。验收脚本使用 Vite 实际监听的端口。默认验收会实际等待 Google 卫星图加载。仅验证无密钥回退时，可在 PowerShell 7 中临时设置 `$env:MOXTON_E2E_GRID='1'`，结束后执行 `Remove-Item Env:MOXTON_E2E_GRID`。

[验收脚本](e2e/run.mjs) 启动 [Go 测试服务](../../backend/internal/server/web_e2e_test.go)，使用实际业务路由、独立数据库 schema、进程内 S3 兼容存储和本地验证码发送器。脚本通过 App 接口写入测毛与 AI 计数样本，再用不同账号的 Chrome 会话验证页面、权限、导出和私有媒体。浏览器结束后，独立 App API 会话回读 Web 写入结果。脚本正常退出时清理测试服务和临时数据，截图保存在被 Git 忽略的 `output/playwright/`。

地图与转场专项验收使用独立测试库和本机 Chrome。在 PowerShell 7 中设置 `$env:MOXTON_E2E_MAP_TRANSFERS='1'` 后运行 `pnpm e2e`，完成后执行 `Remove-Item Env:MOXTON_E2E_MAP_TRANSFERS`。该用例使用网格底图和离线地形，点位、成员、计数、转场与任务完工走 Go 服务。另可运行 `node e2e/zones-map-regression.mjs` 检查桌面、iPad 横屏和 WebGL 回退。

这些测试覆盖共享接口与浏览器操作。Flutter 真机离线同步、实物设备认领、外部通知送达和生产对象存储需要在对应环境单独验收。
