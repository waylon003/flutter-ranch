#!/usr/bin/env bash
# 只安装全新的牧场服务。默认只检查，不修改系统、数据库或宝塔网站。
set -euo pipefail
set +x
cd -- "$(dirname -- "$0")"
unit=moxton-ranch-v1
app=/opt/$unit
conf=/etc/$unit
web=/www/wwwroot/$unit
service=/etc/systemd/system/$unit.service
dbname=moxton_ranch_v1

stop() { printf '已停止：%s\n' "$*" >&2; exit 1; }
case "${1:-check}" in
    check|install) ;;
    *) stop '只支持 check 检查或 install 首次安装。' ;;
esac
case "$(uname -m)" in
    x86_64) binary=moxton-api-amd64 ;;
    aarch64|arm64) binary=moxton-api-arm64 ;;
    *) stop '此包仅适用于 Linux x86_64 或 arm64。' ;;
esac
[[ $(uname -s) == Linux && -d /run/systemd/system ]] || stop '需要带 systemd 的 Linux 服务器。'
for cmd in systemctl useradd getent ss openssl curl sha256sum; do
    command -v "$cmd" >/dev/null || stop "缺少命令 $cmd"
done
sha256sum -c --quiet SHA256SUMS || stop '上传包不完整，请重新解压。'
for dest in "$app" "$conf" "$web" "$service"; do
    [[ ! -e $dest && ! -L $dest ]] || stop "$dest 已存在，不覆盖。"
done
if getent passwd "$unit" >/dev/null || getent group "$unit" >/dev/null ||
   systemctl cat "$unit.service" >/dev/null 2>&1; then
    stop "$unit 用户、组或服务已存在，不重复安装。"
fi
listeners=$(ss -lntH)
if grep -qE ':18081[[:space:]]' <<<"$listeners"; then
    stop '18081 端口被占用，不会关闭已有进程。'
fi
printf '新服务路径和 18081 端口可用，架构为 %s。\n' "$(uname -m)"
if grep -qE ':5432[[:space:]]' <<<"$listeners"; then
    echo '检测到 5432 监听，请确认是 PostgreSQL 并单独新建空库和同名用户 moxton_ranch_v1。'
else
    echo '未发现 5432 监听。请先在宝塔确认本机 PostgreSQL 的端口和专用空库。'
fi
[[ ${1:-check} == install ]] || exit 0
[[ $EUID == 0 ]] || stop '首次安装请用 root 在宝塔终端执行。'

read -rp '本机 PostgreSQL 端口，直接回车用 5432：' port
port=${port:-5432}
[[ $port =~ ^[1-9][0-9]{0,4}$ && $port -le 65535 ]] || stop '端口不正确。'
grep -qE ":${port}[[:space:]]" <<<"$listeners" || stop '本机数据库端口没有监听。'
read -rsp '新空库 moxton_ranch_v1 的同名用户密码：' dbpass; echo
[[ -n $dbpass ]] || stop '数据库密码为空。'
psql=$(command -v psql || true)
for candidate in /www/server/pgsql/bin/psql /www/server/postgresql/bin/psql /usr/pgsql-*/bin/psql; do
    if [[ -z $psql && -x $candidate ]]; then psql=$candidate; fi
done
if [[ -n $psql ]]; then
    tables=$(PGCONNECT_TIMEOUT=5 PGPASSWORD="$dbpass" "$psql" -X -w -At -h 127.0.0.1 -p "$port" -U "$dbname" -d "$dbname" \
        -c "SELECT count(*) FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema')") ||
        stop '新库连接失败，请检查端口、库名、用户名和密码。'
    [[ $tables == 0 ]] || stop '数据库中已有业务表，不在该库上执行迁移。'
else
    read -rp '未找到 psql，无法核实空库。确认已新建专用空库后输入完整库名 moxton_ranch_v1：' confirm
    [[ $confirm == "$dbname" ]] || stop '未确认新空库。'
fi
read -rsp '新 Resend 密钥（以 re_ 开头）：' resend; echo
[[ $resend =~ ^re_[a-zA-Z0-9_-]+$ ]] || stop '密钥格式不正确。'
read -rp '新运营台首位管理员邮箱：' email
[[ $email =~ ^[a-zA-Z0-9_.+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]] || stop '邮箱格式不正确。'
read -rsp '设置运营台密码（10 至 128 个字符）：' password; echo
read -rsp '再输入一次运营台密码：' repeat; echo
[[ $password == "$repeat" && ${#password} -ge 10 && ${#password} -le 128 && $password =~ [^[:space:]] ]] ||
    stop '密码不一致或长度不合适。'

# 密钥不经过命令行参数。数据库密码按字节编码，避免 URI 中的保留字符改变连接目标。
encoded=$(printf '%s' "$dbpass" | od -An -v -tx1 | tr -d ' \n' | sed 's/../%&/g')
signing=$(openssl rand -hex 32)
umask 077
useradd --system --user-group --no-create-home --shell /sbin/nologin "$unit"
install -d -m 0750 -g "$unit" "$conf"
install -d -m 0755 "$app" "$web"
install -m 0755 "$binary" "$app/api"
install -m 0644 ranchadmin.nginx.conf "$app/ranchadmin.nginx.conf"
cp -R web/. "$web/"
chmod -R u=rwX,go=rX "$web"
cat >"$conf/api.env" <<EOF
APP_ENV=production
GIN_MODE=release
HTTP_ADDR=127.0.0.1:18081
TRUSTED_PROXIES=127.0.0.1
DATABASE_URL=postgres://$dbname:$encoded@127.0.0.1:$port/$dbname?sslmode=disable
API_SIGNING_KEY=$signing
ENABLE_ADMIN_API=true
ENABLE_OBJECT_STORAGE=false
AUTH_CODE_SENDER=resend
RESEND_FROM="Moxton Ranch <ranch@service.moxton.ai>"
RESEND_API_KEY=$resend
EOF
escaped=${password//\\/\\\\}
escaped=${escaped//\"/\\\"}
printf 'ADMIN_BOOTSTRAP_EMAIL=%s\nADMIN_BOOTSTRAP_PASSWORD="%s"\n' "$email" "$escaped" >"$conf/bootstrap.env"
unset password repeat escaped dbpass encoded resend signing
install -m 0644 "$unit.service" "$service"
systemctl daemon-reload
systemctl enable --now "$unit.service"
for attempt in {1..30}; do
    if systemctl is-active --quiet "$unit" &&
        curl -fsS --noproxy '*' --max-time 2 'http://127.0.0.1:18081/api/v1/system/legal?locale=zh-CN' 2>/dev/null | grep -q '"terms_markdown"'; then
        rm -- "$conf/bootstrap.env"
        systemctl restart "$unit.service"
        for retry in {1..15}; do
            if curl -fsS --noproxy '*' --max-time 2 http://127.0.0.1:18081/api/v1/auth/social 2>/dev/null | grep -q '"enabled":false'; then
                echo "登录 API 已就绪。请将新网站 ranchadmin.moxton.ai 的根目录设为 $web，使用包内 ranchadmin.nginx.conf。"
                exit 0
            fi
            sleep 1
        done
        break
    fi
    sleep 1
done
stop "请查看 journalctl -u $unit -n 20 --no-pager，修正 $conf 下的配置后只重启本服务。不要重复安装。"
