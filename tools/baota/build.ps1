# 从仓库构建宝塔首次安装包。包内只包含 Linux 可执行文件、Web 静态文件和部署脚本。
[CmdletBinding()]
param([switch]$UseBrowserMapsKey)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$out = Join-Path $repo 'build/baota'
$stage = Join-Path $out ([guid]::NewGuid().ToString('N'))
$bundle = Join-Path $stage 'moxton-ranch-v1'
$null = New-Item -ItemType Directory -Path $bundle -Force
$archive = Join-Path $out 'moxton-ranch-v1.tar.gz'

Push-Location (Join-Path $repo 'backend')
try {
    $env:CGO_ENABLED = '0'
    $env:GOOS = 'linux'
    foreach ($arch in 'amd64', 'arm64') {
        $env:GOARCH = $arch
        go build -trimpath -buildvcs=false -ldflags '-s -w' -o "$bundle/moxton-api-$arch" ./cmd/api
    }
} finally { Pop-Location }

Push-Location (Join-Path $repo 'apps/web_admin')
try {
    $env:ENABLE_SMS_AUTH = 'false'
    if (-not $UseBrowserMapsKey) { $env:VITE_GOOGLE_MAPS_API_KEY = '' }
    pnpm exec vite build --outDir "$bundle/web"
} finally { Pop-Location }
foreach ($file in 'install.sh', 'enable-social.sh', 'moxton-ranch-v1.service', 'ranchadmin.nginx.conf') {
    $source = Get-Content -LiteralPath (Join-Path $PSScriptRoot $file) -Raw
    $source.Replace("`r`n", "`n") | Set-Content -LiteralPath (Join-Path $bundle $file) -NoNewline -Encoding utf8NoBOM
}
$hashes = Get-ChildItem -LiteralPath $bundle -Recurse -Force -File | ForEach-Object {
    $name = [IO.Path]::GetRelativePath($bundle, $_.FullName).Replace('\','/')
    if ($name -match '(?:^|/)(?:\.env|.*\.(?:p8|pem|key|map|log)$)') { throw "安装包中存在不应发布的文件 $name" }
    (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant() + '  ' + $name
}
(($hashes -join "`n") + "`n") | Set-Content -LiteralPath "$bundle/SHA256SUMS" -NoNewline -Encoding utf8NoBOM
tar -czf $archive -C $stage moxton-ranch-v1
Get-FileHash -LiteralPath $archive -Algorithm SHA256 | Format-List Path, Hash
