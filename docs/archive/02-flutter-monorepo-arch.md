# Flutter Monorepo 与设备插件架构

版本：1.0；定稿日期：2026-12-10。对应 `01-v1-product-spec.md` 与 `03-backend-openapi-and-sync.yaml`。Flutter 六个包与宿主、Go 四个后端模块的空壳已按本文件目录创建；业务实现仍按 Phase 1 计划推进。

## 1. 架构决策

客户端为纯 Flutter Monorepo，由 Melos 管理；地图采用 `google_maps_flutter`，图表采用 `fl_chart`，结构化离线数据存 SQLite，Dart 补丁采用 Shorebird。Android 与 iOS 是同级交付目标；核心业务 0 WebView。

插件是编译期独立 Dart 包，经同一个 `RanchDevicePlugin` 接口注册；不承诺运行时加载任意二进制。v1 只注册测毛仪实现。v2 产品类型进入共享注册类型，具体插件目录在实际开发时创建；不生成空实现。

统一后端为 Go + Gin 模块化单体，共用 PostgreSQL 和对象存储；PC 与 App 使用同一 OpenAPI、租户和角色，不建立 App 专属的重复业务服务。

## 2. 包边界与依赖方向

当前 Monorepo 空壳目录：

```text
apps/
  ranch_app/                   宿主、启动、主导航、组合注册与平台工程
packages/
  ranch_core/                  身份/租户上下文、两种网络、同步调度、能力边界
  ranch_device_api/            RanchDevicePlugin、设备描述与会话公共契约
  ranch_data/                  SQLite、文件索引、云端 DTO 映射与持久化
  ranch_ui/                    Moxton 主题、公共组件、五态与无障碍
  ranch_features/              登录、牧场、地图、报告入口、我的等宿主功能
  plugin_wool_analyzer/        测毛仪协议、检测领域、工作台、报告内容与导出
```

v2 目标包名固定为 `plugin_ai_camera`、`plugin_rfid_printer`。设备插件依赖 `ranch_device_api`、共享基础能力与 UI；宿主在组合入口注入插件和服务，插件不反向导入 App，不直接调用另一插件。测毛仪报告详情由测毛仪包提供，宿主报告入口负责当前牧场筛选与聚合路由。

`ranch_device_api` 只依赖 Dart/Flutter 基础类型与契约，不依赖 SQLite 或具体网络库。`ranch_data` 以仓储实现连接持久化与云端 DTO；`ranch_core` 定义所需端口，避免 core/data 双向依赖。各功能使用仓储接口，不在 Widget 里散落数据库、HTTP、平台通道调用。工程实现锁定 `flutter_riverpod` 管理状态，`go_router` 提供保留各 Tab 栈的路由与身份/牧场守卫，`drift` 提供强类型 SQLite 和事务，Flutter ARB 生成中英资源，`flutter_secure_storage` 隔离保存云端和设备会话令牌。

当前包依赖方向固定为：`ranch_device_api → ranch_core`、`ranch_data → ranch_core`、`ranch_ui` 无内部依赖、`ranch_features → ranch_core + ranch_data + ranch_ui`、`plugin_wool_analyzer → ranch_core + ranch_data + ranch_device_api + ranch_ui`、`ranch_app → 六个包`。测毛仪插件通过 `ranch_data` 访问同一 Drift 数据库，在事务提交记录后再 ACK。包间版本统一为 `0.1.0`，Dart Pub workspace 负责本地解析；Melos CLI 锁在 `8.10.2`。

Melos 负责多包依赖、全包格式化、分析和测试；版本与 workspace 语法在工程初始化时按当时 Flutter/Dart/Melos 兼容矩阵锁定。

## 3. `RanchDevicePlugin` 契约

下表是必须实现的接口语义，后续编码可按表生成 Dart 类型；此处不是可执行代码。

| 成员 | 输入/输出 | 约束 |
| --- | --- | --- |
| `productType` | `wool_analyzer / ai_camera / rfid_printer` | 稳定协议值；与后端 `devices.product_type` 一致；未知类型保留只读提示，不能跳错误插件 |
| `descriptor` | 产品名的本地化键、图标资源、支持能力集合 | 产品能力不等于 OS 权限；v1 不启用 v2 产品入口 |
| `parseConnectionCode(raw)` | 原始二维码 → 可空 `DeviceConnectionTarget` | 仅解析本产品目标；不连接、不持久化令牌、不改变全局网络 |
| `connect(target, context)` | 目标与锁定上下文 → `DeviceSession` | 可取消；验证身份；由宿主能力请求器触发系统权限/入网；不得静默切换牧场 |
| `buildDevicePage(session)` | 会话 → Flutter 页面 | 提供产品工作台；统一返回/取消行为；页面销毁不清除已提交任务 |
| `buildReportPage(recordRef, context)` | 记录引用与当前授权 → Flutter 页面 | 从仓储读取记录；不依赖仍然连接设备；支持离线 |
| `disconnect(session)` | 指定会话 → 完成结果 | 幂等关闭该会话；保留 SQLite 记录与待重试队列，不影响别的网络会话 |

`DeviceConnectionTarget` 包括 `productType`、可空的预期设备 SN、`localBaseUri`、连接模式 `lan/ap/manual`、短时设备令牌及可空的热点信息。令牌只在会话安全存储中短时保存，禁止序列化到日志、分析事件或普通 SQLite 字段。

`DeviceSession` 包括已验证的设备身份、会话 ID、连接状态流、可取消生命周期及设备局域网传输句柄。`context` 包括 `userId`、锁定的 `ranchId`、角色快照、locale、仓储和宿主能力端口。云端授权、局域网可达、板端会话认证是三件不同的事。

统一连接状态为 `disconnected / connecting / ready / interrupted / failed`；下载、导入、ACK、云端备份是各自任务状态，不能用一个「设备在线」布尔值替代。没有「所有产品通用的开始测量/OTA/打印」方法；这些能力属于各插件，避免 v1 被迫实现无意义接口。

## 4. 双网络通道

| 通道 | 职责 | 强制约束 |
| --- | --- | --- |
| `CloudHttpClient` | HTTPS 云端身份、牧场、设备归属、报告与上传签名 API | 加云端身份凭据；校验租户上下文；不把云端请求绑定设备 Wi-Fi；401/403 暂停对应账号/牧场任务 |
| `DeviceLocalHttpClient` | 板端 HTTP 8080、结构化拉取、ACK、图片、未来摄像机 AP | 仅使用设备会话令牌；按请求/会话选择局域网通道；不携带云端 Token/Cookie；禁止跨源重定向 |

对象存储上传使用后端返回的预签名 HTTPS URL 与精确请求头，不沿用云端认证拦截器，不附带云端 Bearer Token。把预签名 URL 当短期秘密处理；不把任意对象 URL 当可读取设备的代理入口。

局域网码只接受可校验的私有网段 IP、端口 8080 与允许的路径；禁止公网地址、loopback、用户信息、任意端口、DNS 重绑定目标和跳转到新 host。先验证 SN/会话身份再取数据；裸旧 URL 只作识别入口，须完成新协议授权，不能自动降级成无认证访问。

Android 入网不能通过全进程网络绑定把云端请求全部改道；iOS 不假设可任意指定全局路由。两端都以局域网真实请求验证可达性，以云端真实请求验证互联网；Wi-Fi 图标、网络类型和「有链路」均不能证明云可用。热点无互联网时允许本地同步，云队列等待路由恢复。系统确认、用户取消、手动设置返回与 IP 改变均是正式路径。

## 5. 本地数据与持久化边界

SQLite 是手机结构化记录的事实来源；检测内容在首次成功提交后不可覆盖。原图放应用私有文件目录，数据库只存索引与校验信息，不把 4K 图片 BLOB 塞入记录表。

| 本地集合/表职责 | 关键数据 |
| --- | --- |
| 账号/牧场授权缓存 | 用户、牧场、角色、缓存时间；按账号隔离，Token 另入系统安全存储 |
| 分区/设备/羊群缓存 | 当前牧场元数据、GeoJSON、更新时间；离线只读地图 |
| 批次与来源映射 | 本机批次 ID、设备 SN、整数板端 `cui_batches.id`、唯一 `batch_name`、可空云端规范批次 ID、锁定牧场/羊群/分区 |
| 羊只与记录 | 耳标字符串、原始 `time`、可空 `measured_at`、原始统计、31/256 分箱、复测分组/序号、耗时与图片数量 |
| 同步队列 | 结构化 ACK 状态、云端记录状态、重试次数、下次重试时间、错误码 |
| 图片文件索引 | `record_id + photo_index + variant`、临时/正式路径、字节数、SHA-256、下载/上传状态 |

一个本地事务提交批次映射、羊只 upsert、完整记录、待 ACK/待云同步任务。事务提交之前没有 ACK；提交后 ACK 与云同步可独立推进。进程恢复扫描持久化任务，不依赖页面内存。数据库迁移必须前向兼容仍可回滚的 Dart 补丁，破坏性迁移不能依赖补丁回滚恢复。

本机可保存多个牧场；读取按已登录账号和 ranchId 过滤。未上传数据不能随退出静默清空；退出时提供保留在受账号保护存储中或先处理的明确路径。账号被远程撤权时暂停上传和刷新，避免把待传数据改投其他牧场；恢复权限或经过有权人员处理后继续。

## 6. 结构化同步状态与幂等

```mermaid
flowchart LR
  A[板端已完成记录] --> B[校验并提交 SQLite 事务]
  B --> C[回传结构化 ACK]
  C --> D[板端 MC_SYNC_DELIVERED 可重导]
  B --> E[持久化云同步队列]
  E --> F[有网且授权有效]
  F --> G[云端 record_id 幂等入库]
  B --> H[用户按需取图]
  H --> I[校验后保存本机文件]
  I --> J[预签名直传并完成确认]
```

ACK 状态为 `pending / confirmed / failed`，云端结构化状态为 `pending / synced / conflict / blocked`；分别持久化。板端 `MC_SYNC_DELIVERED` 只表示手机收到结构化数据，不能映射到云端 `synced`。图片为独立的 `not_cached / downloading / cached / uploading / uploaded / unavailable / failed`。

同步器分页拉取结构化记录，以 `record_id` 去重。分页游标使用板端稳定顺序与高水位，不采用会因 ACK 移除记录而跳页的 offset。拉取失败继续已有游标；ACK 成功但响应丢失可再次发同一请求。重导通过 `include_delivered=true` 获取仍保留的记录，不重建 UUID。

云端上传先确保设备归属已确认，再以设备与板端批次标识获取规范云端批次 ID，随后提交记录。不同手机生成的本机批次 ID不作为同源批次的唯一云端身份。云端每条记录单独事务：校验租户/设备/批次、判断 UUID 幂等或冲突、upsert 羊只、插入记录。批量响应逐条报告成功、重复、拒绝，客户端只确认已成功项。退避重试须有上限和用户重试入口，不自动重试权限错误、数据冲突或校验错误。

新同步接口使用 `record_id`；旧 `GET /api/record?id=...` 的 `id` 仅在协议边界映射，不重新生成 UUID。板端 `batch_id` 是 `cui_batches.id` 自增整数，`batch_name` 是该批次唯一显示名；本机与云端同时保留来源 ID 和名称。ACK 项只传 `record_id`、整数 `batch_id` 和可选 `payload_sha256`，不回传直方图。`stats` 与 `distribution` 不做单位换算。31 档直方图使用 1 μm 宽箱，最后一档为 `[30,+∞)` 溢出合箱；256 档分布从 0 μm 起，无溢出箱，`bin_width_um` 为 `2^k` 动态步长，1 μm 时 `>=256 μm` 样本触发翻倍并合并相邻箱。两种分箱总和均须等于 `stats.points`，每个计数检查 uint32 范围。`mode` 为 `0=standard / 1=fast / 2=detailed`，`source` 为 `0=barcode / 1=manual / 2=temporary`。统计记录另保存 `retest_group`、`retest_number`、可选 `elapsed_seconds` 与 0..100 或兼容旧记录 null 的 `light`。

## 7. 图片、报告与地图

图片取图协议沿用 `/api/photo` 路径，新增标准参数/鉴权见 03；本轮不声称旧固件已支持参数标准化。下载支持取消和原子落盘，失败可重下；只有在服务器实际支持且校验一致时才续传，不凭空假设 Range。上传预签名过期后重新签发；后端确认对象存在、归属、长度和校验和后，才能记录在 `wool_records.photos` JSONB 中。

报告在本地数据上生成 PDF/长图；包含设备、批次、耳标、时间可信度、检测统计、图表与图片缺失说明。缓存字体/标识/资源必须跟基础包发布，使离线导出不依赖云端字体或网页。超长报告分段渲染，避免一次创建不可控尺寸位图；PDF 支持分页，长图达到平台内存/尺寸限额时分张输出并说明。

地图在线由原生地图承载卫星底图和 Polygon 覆盖物；离线由 Flutter 绘制自有 GeoJSON 轮廓并配列表，不依赖卫星瓦片缓存是否碰巧命中。允许 `boundary_geojson=null` 的命名分区先创建和绑定设备，联网后补画。GeoJSON 统一 WGS84 `[longitude, latitude]`；Flutter 地图坐标转换只在适配边界执行。编辑仅在线提交，保留未保存绘制稿供返回后恢复，不把草稿显示为已保存分区。

## 8. v1 原生能力预埋与验收清单

「预埋」指必要平台能力、配置、生命周期与测试边界；不为 v2 预装播放器、打印 SDK 或多余权限。

| 能力 | Android v1 | iOS v1 | v1 验收 / v2 边界 |
| --- | --- | --- | --- |
| 相机扫码 | 按使用时申请相机权限 | 按使用时申请相机权限与用途说明 | 拒绝、永久拒绝、设置返回、低光扫码 |
| 局域网 HTTP | 限制仅设备通信所需的明文流量例外 | 配置实际所需的本地网络权限与传输例外 | 以目标系统版本真机验证，不放开任意云端 HTTP |
| Wi-Fi 热点接入 | 系统确认式入网、附近设备/定位权限按版本适配 | 系统允许的热点配置、所需 entitlement 和本地网络说明 | 局域网/AP/手动设置返回三路径；不承诺静默入网 |
| 网络生命周期 | 每会话局域网传输与云通道独立 | 本地可达探测、前后台恢复 | 断开热点恢复原网络，不泄露云端凭据 |
| 本地 SQLite/文件 | 应用私有持久化、低空间处理 | 应用私有持久化、低空间处理 | 杀进程/重启恢复；原图不进系统相册，避免额外权限 |
| 安全凭据 | 系统安全存储 | Keychain 对应安全存储 | Token 不进普通日志/SQLite；账号切换隔离 |
| PDF/图片分享 | 系统分享与选择保存目标 | 系统分享与选择保存目标 | 无互联网、中英文、分页/分张、取消和失败 |
| 地图与定位 | 原生地图凭据限制、按需定位 | 原生地图凭据限制、按需定位 | 不授权定位仍可查看牧场坐标；卫星图与划区真机验收 |
| 后台恢复 | 长任务仅在平台允许时执行；必要提示遵循系统规则 | 接受系统可能挂起任务 | 核心保证是持久化与可续办，不承诺永远后台运行 |
| 国际化/无障碍 | 中英、读屏、文字放大、触控目标 | 中英、VoiceOver、文字放大、触控目标 | 状态不只靠颜色；动态字体不遮挡关键操作 |
| 更新 | Shorebird 兼容的基础发行包 | Shorebird 兼容的基础发行包 | 签名、补丁回滚、本地库迁移兼容；原生变更发新基础包 |
| BLE/视频/OTA/打印 | v1 定义能力端口边界 | v1 定义能力端口边界 | v2 才增加真实实现、SDK、用途说明和系统权限，不在 v1 索要 |

必须在联网、设备 Wi-Fi 无互联网、完全无网络、局域网权限拒绝、相机拒绝、系统入网取消、存储不足、前后台挂起、账号失效这些状态下分别验证 Android/iOS。最低系统版本和具体机型矩阵在工程建立时依据目标客户设备确定，不在本轮凭空指定。

## 9. 后端领域与数据契约约束

Go 工程按 `auth_system / ranch_zone / livestock / device_wool` 分模块，模块内部保留 handler、服务与数据库访问职责；单个进程、单个数据库，不拆微服务、不引入消息总线、低代码或重复权限系统。PC 与 App 都只信任服务端判定的身份和牧场成员关系。

所有租户表携带 `ranch_id`；联合外键/查询同时校验资源与牧场，不能先按全局 ID 读取后漏做授权。跨租户的不存在/无权访问统一 404，当前牧场内角色不足 403。`record_id` 全局 UUID 主键碰撞跨租户时只返回通用冲突，不泄露另一牧场资料。

`flocks.number` 牧场内唯一；`sheep` 唯一键 `(ranch_id, animal_id)`；云端来源批次唯一 `(ranch_id, device_id, source_batch_id)`，其中 `source_batch_id` 保持板端自增整数。批次首次同步名称取板端 `batch_name`，牧场人员修改后的云端名称不会被后续板端拉取覆盖。设备有来源记录后不可跨牧场迁移；解绑停用设备而不删除检测外键。报告记录不可改写，图片元数据和备份状态可以独立补充。

九表中可用普通字段/JSONB 存账号会话摘要、成员邀请、分箱与图片元数据；不引入第十张业务表。验证码/邀请等短时状态的存储与限流要在单体内落实，不能因为限定表数省掉一次性消费、过期和重放防护。反馈写对象存储并返回引用，不引入任务管理模块。

## 10. 发布、验证与已知边界

后续工程按「契约验证 → 各包静态检查 → 同步核心测试 → 双端真机验证」推进。必须覆盖 SQLite 成功后才 ACK、ACK 不等待图片、重复 UUID/批次、多租户越权、耳标字符串、高精度分布、图像独立上传、离线导出、地图五态和补丁回滚兼容。

Shorebird 官方 FAQ 说明补丁只改特定基础版本的 Dart 代码；原生代码、资源或 Flutter 版本变更需要新基础发行包。因此未来加入相机、BLE、播放器、OTA 或打印的原生依赖时先发布基础包；不能用「已预留插件位」承诺仅靠 Dart 热补丁上线新原生能力。

资料核对：本轮 Context7 查询不可用，已直接核对 [Shorebird FAQ](https://docs.shorebird.dev/code-push/faq/) 与 [OpenAPI 3.1.1 规范](https://spec.openapis.org/oas/v3.1.1.html)。Melos 精确配置、两端系统 API/权限组合与最低系统版本尚未工程验证；本文件定义应达到的行为与约束，不代表具体 SDK 已集成成功。板端源码缺席与量产固件联调门槛见 01 第 10 节及 03 的 `x-firmware-integration-gates`。
