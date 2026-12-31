# Go 后端联调

在仓库根目录设置环境变量，然后进入 `backend/` 运行 `go run ./cmd/api`。进程先应用迁移，再监听 `HTTP_ADDR`（默认 `:8080`）。开发环境可另开终端运行 `go run ./cmd/dev-s3`，本地桶仅存于内存。

## 一期配置

| 变量 | 配置方式 |
| --- | --- |
| `DATABASE_URL` | PostgreSQL 连接串。测试单独使用 `TEST_DATABASE_URL`，仅指向可丢弃的测试库。 |
| `API_SIGNING_KEY` | 至少 32 字节，重启和多实例间保持一致。 |
| `AUTH_CODE_SENDER` | 生产可选 `resend` 或 `webhook`。本地 `development` 需同时设置 `APP_ENV=development`、非 release 模式和私有目录 `AUTH_DEV_INBOX`。 |
| `RESEND_FROM` 与 `RESEND_API_KEY` | 直连模式使用已验证域名的发件地址和仅限该域的发送密钥。通过部署平台密钥管理注入后端，禁止入库、提交或下发前端。 |
| `AUTH_DELIVERY_URL` 与 `AUTH_DELIVERY_BEARER` | Webhook 模式使用受控 HTTPS 网关，10 秒超时，禁重定向，仅接受 2xx。POST JSON 包含 event、kind、identifier、locale、subject、text，验证码另有 purpose，邀请另有 invitation_id。禁止网关记录请求正文和凭据。 |
| `AUTH_REFRESH_DAYS` | 默认为 90，允许 90～180。每次成功刷新从当前时间重新计算。 |
| `ENABLE_OBJECT_STORAGE` | 默认 `true`，缺 S3 配置仍会阻止启动。新站仅联调登录可显式设为 `false`，禁用反馈提交、私有附件、照片、视频、APK 等对象存储操作。开通存储后填齐下列配置并改回 `true`。 |
| `S3_ENDPOINT`、`S3_BUCKET`、`S3_ACCESS_KEY_ID`、`S3_SECRET_ACCESS_KEY` | 默认区域 `ap-southeast-2`，可用 `S3_REGION` 修改。开发服务地址 `127.0.0.1:19000`，本机使用 `S3_USE_TLS=false` 和 `S3_PATH_STYLE=true`。 |
| `CORS_ALLOWED_ORIGINS` | API 与 dev-s3 进程分别读取。按需配置逗号分隔的完整来源，例如 `http://localhost:5173,http://127.0.0.1:5173`。不带路径和结尾斜杠，禁止通配符，默认不允许跨源。 |
| `ENABLE_ADMIN_API` | 默认 `false`，显式设为 `true` 后注册 `/api/admin/v1`。 |
| `ADMIN_BOOTSTRAP_EMAIL`、`ADMIN_BOOTSTRAP_PASSWORD` | 首次启用运营台时同时注入。密码 10 到 128 个字符，首个账号角色为 `super_admin`。仅在管理员表为空时初始化，成功后可移除这两项配置。 |
| `REQUIRE_DEVICE_REGISTRY` | 默认 `false`，允许未登记的 SN 直绑。量产环境建议设为 `true`。有台账时始终检查型号和吊销状态。 |
| `DEVICE_CLAIM_PUBLIC_KEYS` | 可选，旧设备的 SN 到 Base64 公钥 JSON 映射。携带签名时只在台账没有该 SN 的情况下回退。 |

迁移 `000004_platform_admin.sql` 之前，可在原有数据库检查大小写重复的 SN。

```sql
SELECT upper(device_sn), count(*)
FROM devices GROUP BY upper(device_sn) HAVING count(*) > 1;
```

有碰撞时迁移会回滚，需根据实际设备归属核对重复数据。停用仍占用 SN。售后解绑须填写原因，解绑和审计同事务提交，原牧场保留历史。直绑只验证台账和占用关系，不提供硬件签名持有证明。

## Web 图片直传

在私有 OSS 桶的跨域设置中允许来源 `https://ranchadmin.moxton.ai`、方法 `PUT` 和 `GET`、请求头 `Content-Type` 和 `X-Amz-Checksum-Sha256`。浏览器自动设置 `Content-Length`。桶需响应 `OPTIONS` 预检。API 的 `CORS_ALLOWED_ORIGINS` 仅控制 API 服务，不能替代桶的规则。保持桶私有，业务令牌只发给 API。

在 `apps/web_admin` 目录配置独立测试库 `TEST_DATABASE_URL` 后运行 `pnpm build` 和 `node e2e/run.mjs --photos --dist`，可用临时私有桶验证固定资产、报修、流水凭证和任务照片。生产验收还需从站点发起上传，确认桶的预检和直传均返回 2xx，随后确认接口成功且签名预览可显示。

## Resend 直连

在 Resend 的 Domains 验证 `service.moxton.ai`，按控制台配置 SPF、DKIM 并检查 DMARC。发信无需添加 Webhooks 回调。生产使用部署平台的密钥管理。邮件配置测试运行 `pwsh -NoProfile -ExecutionPolicy Bypass -File .\tools\test_resend.ps1`，只需 API Key 和一个测试收件地址，无需数据库。

```powershell
$env:AUTH_CODE_SENDER = 'resend'
$env:RESEND_FROM = 'Moxton Ranch <ranch@service.moxton.ai>'
$env:RESEND_API_KEY = Read-Host 'Resend 密钥' -MaskInput
Set-Location E:/moxton-Ranch-rebuild/backend
go run ./cmd/api
```

本地该设置仅在当前进程及其子进程生效。不要将密钥放进仓库、业务库或前端。测试脚本 `tools/start_cloud_lab.ps1` 使用本地收件箱。生产发信还需检查真实收件与退信。

迁移 000006 会撤销原单因素管理员会话。管理员首次登录扫码绑定验证器，离线保管一次性恢复码。恢复码或应急邮箱验证通过后需重新绑定。TOTP 种子加密依赖稳定的 `API_SIGNING_KEY`，轮换前须迁移密文或准备恢复流程。挑战仅保存在进程内，多实例需保证同一流程路由到同一实例。

## Google 与 Apple 成对登录

迁移 `000007_user_identities.sql` 用提供商和 `sub` 关联用户，每个用户最多绑定一个 Google 和一个 Apple 身份。首次授权需明确选择建号或用原账号凭据绑定。Apple 隐藏邮箱可作为验证邮箱，请在 Apple 私密邮件转发服务登记实际发件域名或发件人。第三方建号若只剩一个登录方式，须先设密码或关联另一身份才可解绑。解绑撤销其他会话。

两端都通过系统浏览器或弹窗使用授权码流程，共用服务器端的客户端配置。缺任一项时两个登录入口一起隐藏，邮箱功能独立可用。

| 后端环境变量 | 用途 |
| --- | --- |
| `SOCIAL_API_ORIGIN` | 公网 API 的 HTTPS 源，不含路径和尾斜线 |
| `SOCIAL_WEB_ORIGIN` | 牧场工作台的 HTTPS 源，不含路径和尾斜线，须与发起登录的 Web 来源一致 |
| `GOOGLE_CLIENT_ID`、`GOOGLE_CLIENT_SECRET` | Google Web 应用 OAuth 客户端 ID 和密钥 |
| `APPLE_CLIENT_ID` | 关联主 App ID 的 Apple Services ID。 |
| `APPLE_TEAM_ID`、`APPLE_KEY_ID`、`APPLE_PRIVATE_KEY_PATH` | Apple Team ID、Sign in with Apple Key ID 和 Go API 里挂载的 `.p8` 文件路径。后端每次换取令牌时生成一天有效的 Apple client-secret JWT。私钥只保存在后端 Secret File 中。 |

两家均登记 `${SOCIAL_API_ORIGIN}/api/v1/auth/social/callback`。Google 使用 GET，Apple 使用 POST 表单。Apple 开发者后台同时验证域名。反向代理须隐藏授权码查询串、请求体和跳转响应头。Web 的 `/social-return.html` 和 `/social-return.js` 应按静态资源发布，弹窗需要保留 opener。App 回到 `com.moxton.ranch.auth://callback`。票据和发起端凭据同时验证，五分钟内一次有效。登录开始、回调、兑换需访问同一实例的短时状态。

Web 构建环境同时提供 `APPLE_TEAM_ID` 和 `ANDROID_CERT_SHA256`（正式应用签名证书的大写冒号分隔指纹），生成 `dist/.well-known/apple-app-site-association` 和 `dist/.well-known/assetlinks.json`。以 JSON 类型在工作台域名下直接提供，不经 SPA 重写或跳转。Android 构建环境和 iOS Xcode 构建设置中的 `RANCH_LOGIN_HOST` 取工作台主机名。iOS 签名需启用 Associated Domains。邮件域名与登录域名独立。

上线前以真实客户端验证 Google 与 Apple 在同一账号的跨端登录、Apple 隐藏邮箱首次授权及后续免重复授权、邮箱投递和系统密码自动填充。App 仅在编译时显式传入 `--dart-define=ENABLE_SMS_AUTH=true`、Web 仅在构建环境设置 `ENABLE_SMS_AUTH=true` 时开放手机号入口。本阶段均保持关闭。

## 发布与私有媒体

- APK 通过 `POST /api/admin/v1/app-releases/apk-uploads` 申请直传，上传后将 `upload_id` 和 `completion_token` 作为 `apk_upload` 随版本提交。后端检查实际长度、类型和 SHA-256，再写入 `verified/releases/`。私有 APK 激活前要求存储签名返回 HTTPS 链接。本机 HTTP 存储联调可使用 HTTPS 外链模式，外链摘要由发布者提供，服务端校验格式。
- 浏览器 PUT 只携带签发的上传头，排除由浏览器设置的 `Content-Length`，不附加 API 令牌。实际私有桶须配置来源白名单，放行 `PUT`、`GET`、`Content-Type`、`X-Amz-Checksum-Sha256`，并配置 `staging/` 的 24 至 48 小时清理规则。
- 未激活发版记录时回退 `APP_LATEST_VERSION`、`APP_FORCE_UPDATE`、`APP_ANDROID_DOWNLOAD_URL`、`APP_ANDROID_SHA256` 和 `APP_IOS_STORE_URL`。法务未激活时使用内置版本。激活新版本前须备齐 `zh-CN` 和 `en-AU`，登录使用当前条款版本。
- 验证码、限流和设备签名 nonce 仍保存在进程内。部署多实例前需实现共享短时状态。

## 校验

从仓库根目录运行 `python backend/internal/contract/generate.py` 重新提取云端路由、角色矩阵和 JSON Schema，然后运行 `python tools/contract_validation.py`。Python 依赖见 `tools/requirements-contract.txt`。

在 `backend/` 下运行 `go test -count=1 -v ./...` 和 `go vet ./...`。未配置 `TEST_DATABASE_URL` 时集成测试会跳过。测试使用各自的隔离 schema 和进程内 S3 兼容服务。

## 地图与转场

API 启动自动应用 `000023_v2_5_map_pins_and_transfers.sql`，新增点位表、草场载畜参考值和转场任务目的地。点位权限、地图摘要、完工幂等与计数校准见[现行规范](../docs/CURRENT_SPEC.md)。独立测试库配置后可运行 `go test -count=1 ./internal/server -run 'TestMapPinsLifecycle|TestTransferTaskPosting'`。

## 牧场任务模板与天气

API 启动自动应用 `000022_v2_4_task_templates.sql`。牧场下的 `/task-templates` 支持按创建时间倒序查询、创建、局部更新和软删除。读取要求 `task:read`，写入要求 `task:admin`。事务内按牧场限制 30 个有效模板，超限返回 409 `TASK_TEMPLATE_LIMIT`。请求字段见 [OpenAPI](../docs/03-backend-openapi-and-sync.yaml)，改动后从仓库根目录运行 `python backend/internal/contract/generate.py`。

七日预报按日夜概率最大值和雨量之和计算，缺失项使用全天预报。降雨阈值、任务模板和授权示例见[现行规范](../docs/CURRENT_SPEC.md)。
