#!/usr/bin/env bash
# 支持单独或同时配置 Google 与 Apple 登录，配置失败时自动回滚并保留邮箱登录。
set -euo pipefail
set +x
unit=moxton-ranch-v1
dir=/etc/$unit
url=http://127.0.0.1:18081/api/v1/auth/social
stop() { printf '已停止：%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && -f $dir/api.env ]] || stop '请先完成邮箱登录部署，用 root 运行。'
[[ ! -L $dir/social.env ]] || stop 'social.env 不能是软链接。'
curl --noproxy '*' --max-time 5 -fsS "$url" >/dev/null || stop '请检查邮箱服务的运行状态。'

echo '两家回调地址均为 https://ranchadmin.moxton.ai/api/v1/auth/social/callback'
echo '留空某个平台的字段即可跳过该平台（支持先只配 Google 或只配 Apple）。'

read -rp 'Google Web Client ID（留空跳过 Google）：' google
secret=''
if [[ -n $google ]]; then
    read -rsp 'Google Client Secret：' secret; echo
    [[ $google =~ ^[a-zA-Z0-9._-]+\.apps\.googleusercontent\.com$ && $secret =~ ^[a-zA-Z0-9._~-]+$ ]] ||
        stop '请检查 Google Web 登录凭据。'
fi

read -rp 'Apple Services ID（留空跳过 Apple）：' apple
team=''
kid=''
if [[ -n $apple ]]; then
    [[ -f $dir/apple.p8 && ! -L $dir/apple.p8 ]] || stop "请将 Apple 私钥上传至 $dir/apple.p8"
    openssl pkey -in "$dir/apple.p8" -passin pass: -pubout 2>/dev/null |
        openssl ec -pubin -noout -text 2>/dev/null | grep -q 'prime256v1' || stop '请检查 Apple 私钥格式。'
    read -rp 'Apple Team ID：' team
    read -rp 'Apple Key ID：' kid
    [[ $apple =~ ^[a-zA-Z0-9.-]+$ && $team =~ ^[A-Z0-9]{10}$ && $kid =~ ^[A-Z0-9]{10}$ ]] ||
        stop '请检查 Apple Services ID、Team ID 和 Key ID。'
    chown "root:$unit" "$dir/apple.p8"
    chmod 0640 "$dir/apple.p8"
fi

[[ -n $google || -n $apple ]] || stop 'Google 和 Apple 至少需配置一个平台。'

backup=''
if [[ -f $dir/social.env ]]; then
    backup=$(mktemp)
    cp -p "$dir/social.env" "$backup"
fi

umask 077
{
    echo 'SOCIAL_API_ORIGIN=https://ranchadmin.moxton.ai'
    echo 'SOCIAL_WEB_ORIGIN=https://ranchadmin.moxton.ai'
    if [[ -n $google ]]; then
        printf 'GOOGLE_CLIENT_ID=%s\n' "$google"
        printf 'GOOGLE_CLIENT_SECRET=%s\n' "$secret"
    fi
    if [[ -n $apple ]]; then
        printf 'APPLE_CLIENT_ID=%s\n' "$apple"
        printf 'APPLE_TEAM_ID=%s\n' "$team"
        printf 'APPLE_KEY_ID=%s\n' "$kid"
        printf 'APPLE_PRIVATE_KEY_PATH=%s/apple.p8\n' "$dir"
    fi
} >"$dir/social.env.tmp"
mv -f "$dir/social.env.tmp" "$dir/social.env"
unset secret

if systemctl restart "$unit"; then
    for attempt in {1..15}; do
        body=$(curl --noproxy '*' --max-time 2 -fsS "$url" 2>/dev/null || true)
        if [[ $body == *'"enabled":true'* ]]; then
            [[ -n $backup ]] && rm -f -- "$backup"
            printf '已加载第三方登录配置：%s\n' "$body"
            echo '请前往 https://ranchadmin.moxton.ai/login 完成一次真实授权。'
            exit 0
        fi
        sleep 1
    done
fi

if [[ -n $backup ]]; then
    mv -f "$backup" "$dir/social.env"
else
    rm -f -- "$dir/social.env"
fi
systemctl restart "$unit"
stop '第三方配置未加载，已回滚配置并重启服务，请检查服务日志。'
