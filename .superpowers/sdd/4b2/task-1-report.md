# 4B-2 任务 1：真实身份、账号与牧场实施报告

## 结果

已在指定 worktree 完成真实身份与轻量牧场管理主链路，替换宿主的登录/选牧场占位。默认启动不注入假账号、假牧场或假检测数据；开发牧场仅在 `kDebugMode && ALLOW_DEV_RANCH_BOOTSTRAP` 时注入。

本任务没有修改 `ranch_database.dart`、后端或板端仿真器。共享 worktree 中其他任务的未提交改动由主 agent 管理。

## 实施内容

### 启动、认证和离线恢复

- 真实 Splash 先恢复安全存储中的账号及授权牧场缓存；缓存就绪后进入本机页面，云端资料检查在后台执行，不因网络等待而阻挡离线访问。
- 支持验证码登录/注册、密码登录、重置密码；对接 `/auth/challenges`、`/auth/sessions`、`/auth/sessions/refresh`、`/auth/password-reset`。
- 邮箱输入去两端空格并规范化；国际手机号按 E.164 校验；澳洲十位 `0…` 本地号码转为 `+61…`，不猜测其他无国家码号码。
- 验证码重发倒计时采用服务器 `retry_after`，保留失败输入；登录须先读取并同意服务端 legal 版本。
- 服务条款、隐私使用原生文本展示，同时缓存公开协议供离线读取。
- 访问凭据临近过期时预刷新；并发刷新单飞；校验刷新凭据确实轮换；收到 401 最多重放原请求一次。晚到的并发 401 使用已轮换的会话，不重复消耗旧刷新凭据。
- 401/刷新失效只暂停对应账号云操作，清理该账号云凭据；保留账号身份、授权牧场缓存以及全部本地业务数据。下次离线启动仍可读取该账号缓存。
- 请求校验账号与牧场范围；公开请求剥离 Bearer、Cookie、设备会话头；云端与设备端凭据保持隔离；禁止跟随重定向。
- 云端 HTTP 仅在 debug、显式 `ALLOW_DEV_CLOUD_HTTP` 且构造允许时开放；生产保持 HTTPS。宿主读取 `CLOUD_API_ORIGIN`，默认安全占位域名不含模拟业务数据。

### 账号和系统管理

- 个人资料读取/修改、邮箱/手机改绑挑战与确认。
- 敏感操作使用 `recent_login_token`；近期登录窗口过期会进入重新验证，同一账号校验避免敏感操作意外换到其他账号。
- 反馈支持文本和最多五张 JPEG/PNG 附件，每张不超过 10 MB。先请求受控签名，再使用独立 `http.Client` 直传，提交业务反馈时带上传完成凭据。
- 附件直传要求 HTTPS、未过期的 PUT 签名，拒绝 Authorization/Cookie/设备凭据签名头；不通过云端客户端转发图片。
- 版本手动检查和启动检查已接入。版本接口不可达不阻挡离线工作；`force_update=true` 时呈现升级页并阻止继续进入业务，外部升级地址必须 HTTPS。
- 退出/注销先通过数据库 `pendingAccountBackup(accountId)` 检查当前账号全部牧场的未上云记录和未备份本机原图，显示数量及大小并拦截离开。最终离开前通过宿主 departure guard 再检查一次，避免确认期间新增数据绕过保护。
- 注销拥有牧场或删除非空牧场时保留服务端 409，展示可恢复原因，不级联删除检测历史。

### 牧场和成员

- 牧场列表、选择、创建、资料修改和空牧场删除。
- 创建/编辑采用澳洲八州/领地枚举、按州查询 localities 并选择返回地点、IANA 时区选项；支持 NSW/WA 特殊时区，不使用固定 UTC 偏移代替夏令时。
- 展示并接受当前账号的待接受牧场邀请；创建/加入后刷新真实成员关系和活动牧场。
- 活动牧场切换更新宿主三 Tab 的 scope；提示正在进行的导入仍属于开始时的牧场。
- 四角色 RBAC 实现于共享 core：viewer 不可导入；operator 可导入；owner/admin 管理设备和普通成员；admin 不可管理 owner/admin；仅 owner 修改牧场及删除空牧场。
- 首页挂真实牧场选择入口；我的页面挂真实账号、牧场/成员、legal、反馈、版本入口，去掉占位牧场选择数据。

## 公共接口

`ranch_core` 导出：

- `RanchRole`：`canImport`、`canManageDevices`、`canManageMembers`、`canEditRanch`、`canManageRole(target)`。
- `ranchAuthSessionProvider` 保持现有名字；`RanchAuthSession` 增加近期登录凭据及窗口字段。
- `ranchMembershipsProvider`、`activeRanchIdProvider`、`activeRanchMembershipProvider`、`activeRanchScopeProvider`（nullable）、`activeRanchRoleProvider`、`ranchUserProvider`。
- `ranchCloudPausedAccountsProvider`、`ranchCloudAuthorizedProvider`、`ranchIdentityControllerProvider`、`ranchIdentityStartupProvider`。
- `ranchAccountDepartureGuardProvider`：宿主在最终退出/注销之前验证备份条件。
- `CloudHttpClient.request(method,path,{required scope,body,headers})` 原签名保留；增加 `accountRequest`、`publicRequest`、`refreshSession`。
- `cloudHttpClientProvider` 在宿主根 ProviderScope 绑定动态会话客户端，可供数据同步器直接消费。
- `FeedbackAttachmentUploader` 为反馈签名直传入口。

`ranch_ui` 导出 `RanchStrings.delegate` 与 `RanchStrings.of(context).text(key, args)`。所有本任务新增 UI 文案写入 `app_zh.arb` 和 `app_en.arb`；宿主和现有视觉工具已注册 delegate。主 agent 会继续迁移历史页面已有的 inline 中英文文案。

## 验证

最终执行结果：

| 检查 | 结果 |
| --- | --- |
| `packages/ranch_core`: `flutter test --no-pub` | 13/13 通过 |
| `packages/ranch_features`: `flutter test --no-pub --dart-define=WRITE_IDENTITY_VISUALS=true test/identity_widgets_test.dart` | 8/8 通过 |
| `apps/ranch_app`: `flutter test --no-pub test/widget_test.dart` | 3/3 通过 |
| `apps/ranch_app`: `flutter test --no-pub test/visual_layout_test.dart` | 6/6 通过 |
| core/features/ui/app 各包 `flutter analyze --no-pub` | 均无问题 |
| `git diff --check` | 通过 |

核心测试覆盖并发单飞刷新、一次性轮换校验、401 一次重放与账号暂停、公开请求无凭据、跨账号 scope 拒绝、失效后重启读授权缓存、手机规范化、角色矩阵、签名直传独立凭据。

交互测试覆盖同意协议后登录、澳洲手机号请求体、失败保留密码输入、无牧场及邀请引导、按州地点查询和 IANA 时区。视觉/可访问性自动检查覆盖 360×800、800×900、1×/2× 文字缩放；重检大字体后将标题栏随文本比例增高，表单及主要操作可滚动到达。现有宿主视觉检查覆盖中英、360 dp 和 1×/1.3× 文字。

截图在 `packages/ranch_features/build/identity_qa/signin-{360|800}-{1.0|2.0}.png`。已查看紧凑大字体和展开截图；截图采用 Flutter 测试字体，只证明布局和层级，不作为真实字形/平台读屏验收。Android TalkBack、iOS VoiceOver、系统文件选择器和外部商店跳转仍需真机确认。

## 主 agent 后续集成边界

- 本任务提供账号级 401 云暂停。403 对应牧场的单独暂停/重新授权由主 agent 在同步运行时进一步接入；云同步队列已有 blocked 语义。
- 主 agent 已接手退出/账号切换清理 `woolActiveSessionProvider`，同时保留设备与检测数据库；设备和扫码入口的角色门禁、地图入口按后续任务集成。
- 真实后端/数据库 HTTP 闭环由主 agent 单独执行。本任务反馈附件通过独立 Mock 传输验证；本机 HTTP S3 桩不满足生产签名 URL 的 HTTPS 校验，因此不将该桩视为真实对象存储 HTTPS 验收。
- 现有 app ARB 与 UI ARB 并存；新增运行时字典已做语言缓存，避免测试/重建重复加载产生空首帧。
- 当前还没有真实发布版本地址、生产 `CLOUD_API_ORIGIN` 或真机签名配置；由部署环境提供，未植入假服务。

本任务采用 Flutter Implementation、Accessibility、Visual QA 技能实施；Context7 查询因连接失败不可用，具体 API 均沿用本仓库现有依赖及编译/分析验证。
