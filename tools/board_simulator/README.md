# 测毛仪 8080 同步仿真器

仿真器按 `docs/03-backend-openapi-and-sync.yaml` 提供板端短会话、稳定游标分页、结构化 ACK、已传重导和按需照片接口。数据仅保存在当前 Python 进程中，每次重启会重新初始化样例和二维码，不连接云端，也不代表真实固件行为。

## 安装与启动

需要 Python 3.10 或更新版本。在仓库根目录打开 PowerShell 7，安装仿真器及样例契约校验依赖：

```powershell
python -m pip install -r tools/requirements-contract.txt -r tools/board_simulator/requirements.txt
python -m tools.board_simulator.server
```

服务监听本机全部网络接口的 `8080` 端口。启动时在 `tools/board_simulator/output/` 生成：

- `lan_qr.png`：指向自动检测到的 RFC1918 私网地址。
- `avd_qr.png`：指向 Android 模拟器访问宿主机的 `10.0.2.2`。
- `test-photo.jpg`：同步照片接口实际提供的 JPEG 测试图。

终端仅打印服务地址和资产路径，不打印含二维码短令牌的网址。二维码令牌在本次启动后 10 分钟到期，设备本地会话有效期为 1 小时。重启服务会生成新二维码，并重置所有 ACK 和样例记录。二维码请求及其他 HTTP 请求不会写入访问日志。

多网卡电脑可手动指定实际 Wi-Fi 私网 IPv4 地址：

```powershell
python -m tools.board_simulator.server --lan-ip 192.168.1.20
```

如果扫描成功但连接超时，请确认手机和电脑在同一个 Wi-Fi 网段、路由器未开启客户端隔离，并在 Windows Defender 防火墙中允许 Python 接收专用网络的 TCP `8080` 连接。仿真器不会更改防火墙规则。

## V2515A 真机验收

1. 用 PowerShell 执行上面的启动命令，保持服务进程运行，并在终端确认打印了 `lan_qr` 文件路径。
2. 将 V2515A 与开发电脑接入同一个 Wi-Fi 网络，允许 App 使用相机扫码。
3. 使用 App 的设备扫码入口扫描 `lan_qr.png`。如电脑有多张网卡，先用 `--lan-ip` 指定与手机同网段的地址并重启，再扫描新二维码。
4. App 应能兑换本地设备会话、分页读取样例记录并逐条 ACK；重新进入同步时，默认列表不再包含已经 ACK 的记录。
5. 开启已传重导后可再次导入相同 `record_id`。查看记录照片时，manifest 显示缩略图和原图，取回的 JPEG 长度与 SHA-256 应和响应头一致。

如果手机当前连的是移动网络或无法访问电脑所在 Wi-Fi，请先在 Android 系统设置中切换到与开发电脑相同的网络；本仿真器不会模拟测毛仪热点或自动连接 Wi-Fi。

## Android 虚拟设备验收

1. 在电脑上启动仿真器，保持其运行。
2. 在 AVD 中启动 App，并扫描 `avd_qr.png`。二维码使用 `10.0.2.2:8080`，这是 AVD 访问开发主机的地址；AVD 和电脑不需要连同一 Wi-Fi。
3. 按真机步骤检查会话、记录导入、ACK、重导和照片校验。

模拟器桥接地址仅适用于 Android AVD。iOS Simulator、实体 iPhone 和实体 Android 手机都应扫描 `lan_qr.png`。

## 校验

```powershell
python -m unittest tools.board_simulator.tests.test_server -v
python tools/contract_validation.py
```

测试覆盖短会话鉴权、ACK 后稳定续页和相同游标重试、游标查询条件绑定、ACK 幂等与紧凑字段、已传记录重导、照片长度和校验和、`410 PHOTO_GONE`、二维码/照片资产生成，以及所有样例记录的 `BoardRecord` 契约校验。
# 4B-2 云端联调补充

云端 Go 服务使用 `HTTP_ADDR=:18080`，把 `:8080` 留给板端。完整步骤、AVD 实测结果及 V2515A 操作见 [端云联调与验收](../../docs/archive/04b2-cloud-e2e-acceptance.md)。

使用 `python -m tools.board_simulator.claim --key-file <本机私钥路径> --output <本机输出目录>` 生成测试 Ed25519 密钥及 `device-claim-public-keys.json`。将公钥 JSON 配入 `DEVICE_CLAIM_PUBLIC_KEYS`；取得真实登录账号与牧场后，再加 `--user-id <UUID> --ranch-id <UUID>` 生成 `claim-proof.txt`。证明绑定账号、牧场与设备，最多有效 5 分钟，不能用 SN 或扫码 token 替代。

二维码及 `connection-codes.json` 含短时设备令牌，只写入本机输出目录。`--qr-ttl-seconds` 默认 600，联调可显式设为 3600；不要把输出、私钥或测试密码提交到 Git。
