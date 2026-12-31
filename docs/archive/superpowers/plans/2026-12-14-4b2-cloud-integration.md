# 4B-2 端云对接实施计划

目标：在 4A 与 4B-1 基线上完成真实认证、四角色牧场、原生卫星地图、结构化和图片云同步，以及 Android 本机联调。

架构：保持六包依赖方向；认证和 HTTP 位于 ranch_core，持久化和云仓储位于 ranch_data，宿主页面位于 ranch_features，设备协议与报告位于 plugin_wool_analyzer。宿主负责注入服务和生命周期调度。

规格：`docs/01-v1-product-spec.md`、`docs/02-flutter-monorepo-arch.md`、`docs/03-backend-openapi-and-sync.yaml`，以及本轮用户给定的 4B-2 验收要求。

全局约束：沿用 Moxton 深色与品牌橙；中英文 UI 文案来自 ARB；核心业务 0 WebView；任何鉴权失败不删未上传数据；查询必须同时限定 userId 与 ranchId；claim_proof 独立于 SN/QR token；对象存储不携带 CloudBearer；冲突不得覆盖或自动循环重试；不修改 rv1126b_device_suite。

## 任务 1：身份、牧场、成员与账号页面

- [x] 扩展安全会话恢复、单次 refresh 轮换、并发 401 单飞刷新与一次重放；终止失效账号的云同步。
- [x] 实现 Splash、邮箱/国际手机验证码/密码登录、澳洲本地手机规范化、密码重置、条款缓存和首次同意。
- [x] 实现资料、标识变更、反馈附件签名直传、版本检查、注销/退出数据保护。
- [x] 实现创建/切换牧场、邀请接受、成员管理和四角色入口限制；删除空牧场 409 展示。
- [x] 测试认证、重放、隔离、默认构建真实启动，并审查。

## 任务 2：原生地图与分区

- [x] 配置 google_maps_flutter 和 Android/iOS 本机 Key 注入；缺 Key 安全降级。
- [x] 实现卫星 Polygon、自绘离线缓存轮廓、分区快速建名、单外环绘制编辑、草稿恢复/离开确认、版本锁保存。
- [x] 测试坐标/闭合/自交/草稿/离线/RBAC，并审查。

## 任务 3：设备、结构化云同步、图片与报告

- [x] 添加按账号牧场限定的缓存/队列仓储、设备 claim 注册与等待确认、规范批次归一、逐项 ingest 和持久冲突详情。
- [x] 添加无鉴权独立对象传输、蜂窝确认、签名 PUT/complete、云端图片下载校验。
- [x] 报告按 record_id 合并本地与游标云记录，批次/羊群筛选、received_at/measured_at 明确区分。
- [x] 宿主自动调度、设备长按管理、权限入口，并测试和审查。

## 任务 4：仿真器、真实服务与验收

- [x] 仿真器生成 Ed25519 claim_proof，配套 DEVICE_CLAIM_PUBLIC_KEYS；云 :18080、板端 :8080。
- [x] 启动 PostgreSQL、S3 测试服务、Go、仿真器；执行真实 HTTP 闭环，再在 AVD 验证应用。
- [x] 全包 analyze、format 检查、test、Go 和 Python 测试；形成中文验收记录和 V2515A 操作步骤。
- [x] 整体审查修复后停止，不进入板端固件开发。

重点复核：并发刷新、跨账号页面残留、网络切换后草稿、签名请求头污染、同 UUID/批次冲突不丢证据。
