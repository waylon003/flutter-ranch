[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$labRoot = Join-Path $repoRoot '.local/4b2'
$registry = Join-Path $labRoot 'processes.json'
if (-not (Test-Path -LiteralPath $registry)) { return }
foreach ($entry in @(Get-Content -LiteralPath $registry -Raw | ConvertFrom-Json)) {
    $process = Get-CimInstance Win32_Process -Filter "ProcessId=$($entry.id)" -ErrorAction SilentlyContinue
    if ($process -and $process.ExecutablePath -eq $entry.executable -and $process.CommandLine.Contains($entry.marker)) {
        Stop-Process -Id $entry.id
    }
}
Write-Host '已停止本轮脚本登记且身份匹配的测试服务，未删除本地数据或停止 PostgreSQL。'
