[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$sender = 'Moxton Ranch <ranch@service.moxton.ai>'
$apiKey = $env:RESEND_API_KEY
$http = $content = $response = $null
try {
    if ([string]::IsNullOrWhiteSpace($apiKey)) {
        $apiKey = Read-Host '粘贴 Resend API Key，然后按回车' -MaskInput
    }
    $apiKey = $apiKey.Trim()
    if ($apiKey -cnotmatch '^re_[a-zA-Z0-9_-]+$') {
        throw '请粘贴以 re_ 开头的完整密钥，不要带引号或命令。'
    }

    $recipient = (Read-Host '测试邮件收件地址，例如 name@gmail.com').Trim()
    $parsed = $null
    if (-not [System.Net.Mail.MailAddress]::TryCreate($recipient, [ref]$parsed) -or $parsed.Address -ne $recipient) {
        throw '收件地址格式不正确。'
    }

    $body = @{
        from = $sender
        to = @($recipient)
        subject = 'Moxton Ranch 邮件配置测试'
        text = "这是 Moxton Ranch Resend 邮件连通性测试。发件地址为 $sender。若收到此邮件，邮件 API Key、发件域和收件投递已连通。"
    } | ConvertTo-Json -Compress

    $handler = [System.Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $http = [System.Net.Http.HttpClient]::new($handler)
    $http.Timeout = [TimeSpan]::FromSeconds(30)
    $http.DefaultRequestHeaders.UserAgent.ParseAdd('Moxton-Ranch/1')
    $http.DefaultRequestHeaders.Authorization = [System.Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer', $apiKey)
    $content = [System.Net.Http.StringContent]::new($body, [Text.Encoding]::UTF8, 'application/json')
    $response = $http.PostAsync('https://api.resend.com/emails', $content).GetAwaiter().GetResult()
    $status = [int]$response.StatusCode
    $responseBody = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
    $result = $null
    if ($responseBody) {
        try { $result = $responseBody | ConvertFrom-Json } catch { $result = $null }
    }
    if ($status -lt 200 -or $status -ge 300) {
        $reason = "Resend 未接受测试邮件（HTTP $status）。"
        if ($status -eq 403 -and $responseBody -match '\b1010\b') {
            $reason += ' 请求被网关拦截，请检查网络代理是否改写了 User-Agent。'
        } elseif ($status -eq 403 -and $result.name -eq 'validation_error') {
            $reason += ' 请确认当前 Resend 团队的 service.moxton.ai 已验证，发件地址在授权域内。'
        } elseif ($status -in 401, 403) {
            $reason += ' 请核对密钥是否有效、所属团队和域名发送权限。'
        } elseif ($status -in 400, 422) {
            $reason += ' 请核对收件地址和发件地址。'
        } elseif ($status -eq 429) {
            $reason += ' 请检查发送频率和额度，稍后再试。'
        }
        throw $reason
    }
    if (-not $result.id) { throw '响应中没有邮件 ID，请先在 Resend 的 Emails 查看记录，避免重复发送。' }

    Write-Host ''
    Write-Host 'Resend 已接受这封测试邮件。'
    Write-Host "收件人：$recipient"
    Write-Host "发件人：$sender"
    Write-Host '请检查收件箱和垃圾邮件。'
    Write-Host '邮件中没有验证码。Resend 接受请求不保证一定投递到收件箱。'
}
catch {
    Write-Error $_.Exception.Message
    exit 1
}
finally {
    if ($response) { $response.Dispose() }
    if ($content) { $content.Dispose() }
    if ($http) { $http.Dispose() }
    $apiKey = $null
}
