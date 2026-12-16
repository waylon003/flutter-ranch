# Go 后端联调

在仓库根目录设置环境变量，然后进入 `backend/` 运行 `go run ./cmd/api`。进程先应用迁移，再监听 `HTTP_ADDR`（默认 `:8080`）。开发环境可另开终端运行 `go run ./cmd/dev-s3`，本地桶仅存于内存。

## 一期配置

| 变量 | 配置方式 |
| --- | --- |
| `DATABASE_URL` | PostgreSQL 连接串。测试单独使用 `TEST_DATABASE_URL`，仅指向可丢弃的测试库。 |
| `API_SIGNING_KEY` | 至少 32 字节，重启和多实例间保持一致。 |
| `AUTH_CODE_SENDER` | 本地可使用 `development`，验证码记录到进程终端。`webhook` 需另配 HTTPS 的 `AUTH_DELIVERY_URL` 与 `AUTH_DELIVERY_BEARER`。 |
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

## 发布与私有媒体

- APK 通过 `POST /api/admin/v1/app-releases/apk-uploads` 申请直传，上传后将 `upload_id` 和 `completion_token` 作为 `apk_upload` 随版本提交。后端检查实际长度、类型和 SHA-256，再写入 `verified/releases/`。私有 APK 激活前要求存储签名返回 HTTPS 链接。本机 HTTP 存储联调可使用 HTTPS 外链模式，外链摘要由发布者提供，服务端校验格式。
- 浏览器 PUT 只携带签发的上传头，排除由浏览器设置的 `Content-Length`，不附加 API 令牌。实际私有桶须配置来源白名单，放行 `PUT`、`GET`、`Content-Type`、`X-Amz-Checksum-Sha256`，并配置 `staging/` 的 24 至 48 小时清理规则。
- 未激活发版记录时回退 `APP_LATEST_VERSION`、`APP_FORCE_UPDATE`、`APP_ANDROID_DOWNLOAD_URL`、`APP_ANDROID_SHA256` 和 `APP_IOS_STORE_URL`。法务未激活时使用内置版本。激活新版本前须备齐 `zh-CN` 和 `en-AU`，登录使用当前条款版本。
- 验证码、限流和设备签名 nonce 仍保存在进程内。部署多实例前需实现共享短时状态。

## 校验

从仓库根目录运行 `python backend/internal/contract/generate.py` 重新提取云端路由、角色矩阵和 JSON Schema，然后运行 `python tools/contract_validation.py`。Python 依赖见 `tools/requirements-contract.txt`。

在 `backend/` 下运行 `go test -count=1 -v ./...` 和 `go vet ./...`。未配置 `TEST_DATABASE_URL` 时集成测试会跳过。测试使用各自的隔离 schema 和进程内 S3 兼容服务。
