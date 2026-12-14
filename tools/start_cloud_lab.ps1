[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$DatabaseUrl,
    [int]$CloudPort = 18080,
    [int]$S3Port = 19000
)
$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$labRoot = Join-Path $repoRoot '.local/4b2'
New-Item -ItemType Directory -Force $labRoot | Out-Null
foreach ($port in @($CloudPort, $S3Port, 8080)) {
    if (Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue) {
        throw "端口 $port 已被占用。请先停止对应测试服务；本脚本不会终止其他进程。"
    }
}
Push-Location $repoRoot
try {
    python -m tools.board_simulator.claim --key-file "$labRoot/device.claim.key" --output $labRoot
    if ($LASTEXITCODE -ne 0) { throw '测试设备密钥生成失败' }
    Push-Location (Join-Path $repoRoot 'backend')
    try {
        go build -o "$labRoot/cloud-api.exe" ./cmd/api
        if ($LASTEXITCODE -ne 0) { throw 'Go API 构建失败' }
        go build -o "$labRoot/dev-s3.exe" ./cmd/dev-s3
        if ($LASTEXITCODE -ne 0) { throw 'S3 测试服务构建失败' }
    } finally { Pop-Location }
    $signingFile = Join-Path $labRoot 'api-signing-key.txt'
    if (-not (Test-Path -LiteralPath $signingFile)) {
        [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)) |
            Set-Content -LiteralPath $signingFile -NoNewline
    }
    $env:DATABASE_URL = $DatabaseUrl
    $env:HTTP_ADDR = "127.0.0.1:$CloudPort"
    $env:API_SIGNING_KEY = Get-Content -LiteralPath $signingFile -Raw
    $env:AUTH_CODE_SENDER = 'development'
    $env:S3_ENDPOINT = "127.0.0.1:$S3Port"
    $env:S3_ACCESS_KEY_ID = 'moxton-local-test'
    $env:S3_SECRET_ACCESS_KEY = 'moxton-local-test-secret'
    $env:S3_BUCKET = 'moxton-local-test'
    $env:S3_USE_TLS = 'false'
    $env:S3_PATH_STYLE = 'true'
    $env:DEV_S3_ADDR = "127.0.0.1:$S3Port"
    $env:DEVICE_CLAIM_PUBLIC_KEYS = Get-Content -LiteralPath "$labRoot/device-claim-public-keys.json" -Raw
    $launched = @()
    try {
        foreach ($service in @('dev-s3', 'cloud-api')) {
            $executable = Join-Path $labRoot "$service.exe"
            $process = Start-Process -FilePath $executable -WorkingDirectory $repoRoot -WindowStyle Hidden `
                -RedirectStandardOutput "$labRoot/$service.out.log" -RedirectStandardError "$labRoot/$service.err.log" -PassThru
            $launched += @{ id = $process.Id; executable = $executable; marker = $executable }
        }
        $pythonPath = (Get-Command python).Source
        $boardOutput = Join-Path $labRoot 'board'
        $process = Start-Process -FilePath $pythonPath -WorkingDirectory $repoRoot -WindowStyle Hidden `
            -ArgumentList @('-u', '-m', 'tools.board_simulator.server', '--qr-ttl-seconds', '3600', '--output', "`"$boardOutput`"") `
            -RedirectStandardOutput "$labRoot/board.out.log" -RedirectStandardError "$labRoot/board.err.log" -PassThru
        $launched += @{ id = $process.Id; executable = $pythonPath; marker = $boardOutput }
    } finally {
        $launched | ConvertTo-Json | Set-Content -LiteralPath "$labRoot/processes.json"
    }
    $ready = $false
    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    while ([DateTime]::UtcNow -lt $deadline) {
        try {
            $null = Invoke-RestMethod -Uri "http://127.0.0.1:$CloudPort/healthz" -TimeoutSec 2
            $null = Invoke-RestMethod -Uri 'http://127.0.0.1:8080/' -TimeoutSec 2
            $ready = $true
            break
        } catch { Start-Sleep -Milliseconds 250 }
    }
    if (-not $ready) { throw "服务未就绪，请查看 $labRoot 下的日志，并用 stop_cloud_lab.ps1 停止本轮进程。" }
    Write-Host "已启动本机测试进程：云端 $CloudPort，S3 $S3Port，板端 8080。"
    Write-Host "开发日志、二维码及测试密钥均在 Git 忽略目录：$labRoot"
    Write-Host 'S3 测试对象仅保存在进程内存中；服务启动详情请查看对应日志。'
} finally { Pop-Location }
