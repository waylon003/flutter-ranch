#!/usr/bin/env bash
# 仅供首次启用 Google 与 Apple，配对配置失败时恢复邮箱登录。
set -euo pipefail
set +x
unit=moxton-ranch-v1
dir=/etc/$unit
url=http://127.0.0.1:18081/api/v1/auth/social
stop() { printf '已停止：%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && -f $dir/api.env ]] || stop '请先完成邮箱登录部署，用 root 运行。'
[[ ! -e $dir/social.env && ! -L $dir/social.env ]] || stop '已有第三方登录配置，不覆盖。'
[[ -f $dir/apple.p8 && ! -L $dir/apple.p8 ]] || stop "请将 Apple 私钥上传至 $dir/apple.p8"
openssl pkey -in "$dir/apple.p8" -passin pass: -pubout 2>/dev/null |
    openssl ec -pubin -noout -text 2>/dev/null | grep -q 'prime256v1' || stop '请检查 Apple 私钥格式。'
curl --noproxy '*' --max-time 5 -fsS "$url" | grep -q '"enabled":false' || stop '请检查邮箱服务的运行状态。'
echo '两家回调地址均为 https://ranchadmin.moxton.ai/api/v1/auth/social/callback'
read -rp 'Google Web Client ID：' google
read -rsp 'Google Client Secret：' secret; echo
read -rp 'Apple Services ID：' apple
read -rp 'Apple Team ID：' team
read -rp 'Apple Key ID：' kid
[[ $google =~ ^[a-zA-Z0-9._-]+\.apps\.googleusercontent\.com$ && $secret =~ ^[a-zA-Z0-9._~-]+$ ]] ||
    stop '请检查 Google Web 登录凭据。'
[[ $apple =~ ^[a-zA-Z0-9.-]+$ && $team =~ ^[A-Z0-9]{10}$ && $kid =~ ^[A-Z0-9]{10}$ ]] ||
    stop '请检查 Apple Services ID、Team ID 和 Key ID。'
chown "root:$unit" "$dir/apple.p8"
chmod 0640 "$dir/apple.p8"
umask 077
set -C
cat >"$dir/social.env" <<EOF
SOCIAL_API_ORIGIN=https://ranchadmin.moxton.ai
SOCIAL_WEB_ORIGIN=https://ranchadmin.moxton.ai
GOOGLE_CLIENT_ID=$google
GOOGLE_CLIENT_SECRET=$secret
APPLE_CLIENT_ID=$apple
APPLE_TEAM_ID=$team
APPLE_KEY_ID=$kid
APPLE_PRIVATE_KEY_PATH=$dir/apple.p8
EOF
unset secret
if systemctl restart "$unit"; then
    for attempt in {1..15}; do
        if curl --noproxy '*' --max-time 2 -fsS "$url" 2>/dev/null | grep -q '"enabled":true'; then
            echo '已加载两家配置。请在 https://ranchadmin.moxton.ai/login 分别完成一次真实授权。'
            exit 0
        fi
        sleep 1
    done
fi
rm -- "$dir/social.env"
systemctl restart "$unit"
stop '第三方配置未加载，已移除本次配置并重启邮箱服务，请检查服务日志。'
