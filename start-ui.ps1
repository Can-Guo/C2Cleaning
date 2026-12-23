#requires -Version 5.1
<#
  轻量级 C 盘清理本地 HTML 可视化控制台（零依赖，基于 .NET TcpListener）
  - 仅监听 127.0.0.1（本机访问），关闭窗口即退出，无后台常驻
  - 不依赖 http.sys / 无需管理员权限 / 无需 URLACL 预留
  - 每次启动生成随机令牌校验 POST 操作，防止跨站误触
  用法：
    双击「打开可视化控制台.cmd」，或运行：
    powershell -NoProfile -ExecutionPolicy Bypass -File start-ui.ps1
#>
[CmdletBinding()]
param(
    [int]$Port = 18765,
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Continue'
$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptDir)) {
    try { $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $scriptDir = (Get-Location).Path }
}
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$builder = Join-Path $scriptDir 'build-dashboard.ps1'
$configPath = Join-Path $scriptDir 'config.json'
$htmlPath = Join-Path $scriptDir 'dashboard.html'
$dataJsPath = Join-Path $scriptDir 'dashboard-data.js'

if (-not (Test-Path -LiteralPath $htmlPath)) {
    Write-Host "找不到 $htmlPath" -ForegroundColor Red
    exit 1
}

# 生成一次性访问令牌
$rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
$tokenBytes = New-Object byte[] 16
$rng.GetBytes($tokenBytes)
$token = ([System.BitConverter]::ToString($tokenBytes) -replace '-', '').ToLowerInvariant()

function Build-StatusJson {
    try {
        $raw = & $psExe -NoProfile -ExecutionPolicy Bypass -File $builder -Quiet -ReturnJson 2>$null
        if ($raw) { return ($raw -join "`n") }
    } catch {}
    return '{}'
}

function Get-ReasonPhrase {
    param([int]$Code)
    switch ($Code) {
        200 { 'OK' }
        400 { 'Bad Request' }
        403 { 'Forbidden' }
        404 { 'Not Found' }
        500 { 'Internal Server Error' }
        default { 'OK' }
    }
}

function Send-HttpResponse {
    param(
        [System.IO.Stream]$Stream,
        [int]$StatusCode,
        [string]$ContentType,
        [byte[]]$Body
    )
    if ($null -eq $Body) { $Body = [byte[]]@() }
    $reason = Get-ReasonPhrase $StatusCode
    $header = "HTTP/1.1 $StatusCode $reason`r`n" +
              "Content-Type: $ContentType`r`n" +
              "Content-Length: $($Body.Length)`r`n" +
              "Cache-Control: no-store`r`n" +
              "X-Content-Type-Options: nosniff`r`n" +
              "Connection: close`r`n`r`n"
    $hb = [System.Text.Encoding]::ASCII.GetBytes($header)
    $Stream.Write($hb, 0, $hb.Length)
    if ($Body.Length -gt 0) { $Stream.Write($Body, 0, $Body.Length) }
    $Stream.Flush()
}

function Send-Json {
    param([System.IO.Stream]$Stream, [string]$Json, [int]$StatusCode = 200)
    $buf = [System.Text.Encoding]::UTF8.GetBytes($Json)
    Send-HttpResponse -Stream $Stream -StatusCode $StatusCode -ContentType 'application/json; charset=utf-8' -Body $buf
}

function Read-HttpRequest {
    param([System.IO.Stream]$Stream)
    $ms = New-Object System.IO.MemoryStream
    $buf = New-Object byte[] 4096
    $headerEnd = -1
    while ($headerEnd -lt 0) {
        $n = $Stream.Read($buf, 0, $buf.Length)
        if ($n -le 0) { return $null }
        $ms.Write($buf, 0, $n)
        $all = $ms.ToArray()
        for ($i = 0; $i -le $all.Length - 4; $i++) {
            if ($all[$i] -eq 13 -and $all[$i+1] -eq 10 -and $all[$i+2] -eq 13 -and $all[$i+3] -eq 10) {
                $headerEnd = $i
                break
            }
        }
        if ($all.Length -gt 65536 -and $headerEnd -lt 0) { return $null }
    }
    $all = $ms.ToArray()
    $headText = [System.Text.Encoding]::ASCII.GetString($all, 0, $headerEnd)
    $lines = $headText -split "`r`n"
    if ($lines.Count -lt 1) { return $null }
    $reqParts = $lines[0] -split ' '
    if ($reqParts.Count -lt 2) { return $null }
    $method = $reqParts[0].ToUpperInvariant()
    $rawTarget = $reqParts[1]
    $qIdx = $rawTarget.IndexOf('?')
    $path = if ($qIdx -ge 0) { $rawTarget.Substring(0, $qIdx) } else { $rawTarget }

    $headers = @{}
    for ($i = 1; $i -lt $lines.Count; $i++) {
        $c = $lines[$i].IndexOf(':')
        if ($c -gt 0) {
            $k = $lines[$i].Substring(0, $c).Trim().ToLowerInvariant()
            $v = $lines[$i].Substring($c + 1).Trim()
            $headers[$k] = $v
        }
    }

    $contentLen = 0
    if ($headers.ContainsKey('content-length')) {
        [void][int]::TryParse($headers['content-length'], [ref]$contentLen)
    }
    $bodyStart = $headerEnd + 4
    $bodyHave = $all.Length - $bodyStart
    $bodyMs = New-Object System.IO.MemoryStream
    if ($bodyHave -gt 0) {
        $take = [math]::Min($bodyHave, $contentLen)
        if ($take -gt 0) { $bodyMs.Write($all, $bodyStart, $take) }
    }
    while ($bodyMs.Length -lt $contentLen) {
        $rem = $contentLen - [int]$bodyMs.Length
        $readMax = [math]::Min($buf.Length, $rem)
        $n = $Stream.Read($buf, 0, $readMax)
        if ($n -le 0) { break }
        $bodyMs.Write($buf, 0, $n)
    }
    $bodyText = [System.Text.Encoding]::UTF8.GetString($bodyMs.ToArray())
    return @{ Method = $method; Path = $path; Headers = $headers; Body = $bodyText }
}

function Start-LoopbackListener {
    param([int]$PreferredPort)
    try {
        $tl = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $PreferredPort)
        $tl.Start()
        return $tl
    } catch {}
    $tl = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $tl.Start()
    return $tl
}

# 启动前先生成最新静态快照
$null = Build-StatusJson

$listener = $null
try {
    $listener = Start-LoopbackListener -PreferredPort $Port
} catch {
    Write-Host "无法启动本地控制台：$($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
$actualPort = $listener.LocalEndpoint.Port
$openUrl = "http://127.0.0.1:$actualPort/?token=$token"

Write-Host '==============================================================' -ForegroundColor Cyan
Write-Host '        C 盘清理 HTML 可视化控制台已启动（仅限本机访问）' -ForegroundColor Cyan
Write-Host '==============================================================' -ForegroundColor Cyan
Write-Host "  地址：$openUrl" -ForegroundColor Green
Write-Host '  提示：点击网页右上角「关闭」或直接关闭本窗口即可停止服务。'
Write-Host '        关闭控制台不影响每周日的 Windows 计划任务。'
Write-Host ''

if (-not $NoBrowser) {
    try { Start-Process $openUrl | Out-Null } catch {}
}

$running = $true
try {
    while ($running) {
        $client = $listener.AcceptTcpClient()
        try {
            $client.ReceiveTimeout = 5000
            $client.SendTimeout = 10000
            $stream = $client.GetStream()
            $req = Read-HttpRequest -Stream $stream
            if ($null -eq $req) { continue }
            $method = $req.Method
            $path = $req.Path

            if ($method -eq 'GET' -and ($path -eq '/' -or $path -eq '/dashboard.html')) {
                $buf = [System.IO.File]::ReadAllBytes($htmlPath)
                Send-HttpResponse -Stream $stream -StatusCode 200 -ContentType 'text/html; charset=utf-8' -Body $buf
                continue
            }
            if ($method -eq 'GET' -and $path -eq '/dashboard-data.js') {
                if (Test-Path -LiteralPath $dataJsPath) {
                    $buf = [System.IO.File]::ReadAllBytes($dataJsPath)
                } else {
                    $buf = [System.Text.Encoding]::UTF8.GetBytes('window.__CLEANUP_DATA__=null;')
                }
                Send-HttpResponse -Stream $stream -StatusCode 200 -ContentType 'application/javascript; charset=utf-8' -Body $buf
                continue
            }
            if ($method -eq 'GET' -and $path -eq '/favicon.ico') {
                Send-HttpResponse -Stream $stream -StatusCode 204 -ContentType 'image/x-icon' -Body ([byte[]]@())
                continue
            }
            if ($method -eq 'GET' -and $path -eq '/api/status') {
                $status = Build-StatusJson
                Send-Json -Stream $stream -Json $status
                continue
            }
            if ($method -eq 'POST' -and $path -eq '/api/config') {
                if ($req.Headers['x-cleanup-token'] -ne $token) {
                    Send-Json -Stream $stream -Json '{"ok":false,"message":"令牌无效，请重新从启动器打开控制台。"}' -StatusCode 403
                    continue
                }
                $parsed = $req.Body | ConvertFrom-Json
                if (-not $parsed -or -not $parsed.thresholds -or -not $parsed.categories) {
                    Send-Json -Stream $stream -Json '{"ok":false,"message":"配置格式不合法"}' -StatusCode 400
                    continue
                }
                $formatted = $parsed | ConvertTo-Json -Depth 6
                [System.IO.File]::WriteAllText($configPath, $formatted, [System.Text.UTF8Encoding]::new($false))
                $status = Build-StatusJson
                Send-Json -Stream $stream -Json ("{`"ok`":true,`"message`":`"配置已保存`",`"status`":$status}")
                continue
            }
            if ($method -eq 'POST' -and $path -eq '/api/action') {
                if ($req.Headers['x-cleanup-token'] -ne $token) {
                    Send-Json -Stream $stream -Json '{"ok":false,"message":"令牌无效，请重新从启动器打开控制台。"}' -StatusCode 403
                    continue
                }
                $obj = $req.Body | ConvertFrom-Json
                $act = [string]$obj.action
                $msg = ''
                $ok = $true

                switch ($act) {
                    'dryrun' {
                        $userScript = Join-Path $scriptDir 'cleanup-C-user.ps1'
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File $userScript -DryRun | Out-Host
                        $msg = '预览扫描完成（DryRun 未删除任何文件）'
                    }
                    'clean-user' {
                        $periodic = Join-Path $scriptDir 'cleanup-periodic.ps1'
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File $periodic -UserOnly | Out-Host
                        $msg = '用户侧清理完成'
                    }
                    'clean-full' {
                        $periodic = Join-Path $scriptDir 'cleanup-periodic.ps1'
                        try {
                            $p = Start-Process -FilePath $psExe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$periodic`"")
                            $msg = "完整清理已结束 (exit=$($p.ExitCode))"
                        } catch {
                            $ok = $false
                            $msg = "未获得管理员权限或已取消：$($_.Exception.Message)"
                        }
                    }
                    'task-install' {
                        $installer = Join-Path $scriptDir 'install-cleanup-tasks.ps1'
                        try {
                            $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$installer`"")
                            if (Test-Path -LiteralPath $configPath) {
                                try {
                                    $cfgNow = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                                    if ($cfgNow -and $cfgNow.task) {
                                        if ($cfgNow.task.frequency -in @('Weekly','Daily')) { $argList += @('-Frequency', [string]$cfgNow.task.frequency) }
                                        if ($cfgNow.task.dayOfWeek) { $argList += @('-DayOfWeek', [string]$cfgNow.task.dayOfWeek) }
                                        if ($cfgNow.task.time) { $argList += @('-At', [string]$cfgNow.task.time) }
                                        if ($null -ne $cfgNow.task.enabled -and (-not [bool]$cfgNow.task.enabled)) { $argList += '-Disabled' }
                                    }
                                } catch {}
                            }
                            $p = Start-Process -FilePath $psExe -Verb RunAs -Wait -PassThru -ArgumentList $argList
                            $msg = "计划任务注册/同步完成 (exit=$($p.ExitCode))"
                        } catch {
                            $ok = $false
                            $msg = "未获得管理员权限或已取消：$($_.Exception.Message)"
                        }
                    }
                    'task-uninstall' {
                        $installer = Join-Path $scriptDir 'install-cleanup-tasks.ps1'
                        try {
                            $p = Start-Process -FilePath $psExe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$installer`"", '-Uninstall')
                            $msg = "计划任务已卸载 (exit=$($p.ExitCode))"
                        } catch {
                            $ok = $false
                            $msg = "未获得管理员权限或已取消：$($_.Exception.Message)"
                        }
                    }
                    default {
                        Send-Json -Stream $stream -Json '{"ok":false,"message":"未知操作"}' -StatusCode 400
                        continue
                    }
                }

                $status = Build-StatusJson
                $resObj = [ordered]@{ ok = $ok; message = $msg; status = ($status | ConvertFrom-Json) }
                Send-Json -Stream $stream -Json ($resObj | ConvertTo-Json -Depth 8 -Compress)
                continue
            }
            if ($method -eq 'POST' -and $path -eq '/api/shutdown') {
                if ($req.Headers['x-cleanup-token'] -ne $token) {
                    Send-Json -Stream $stream -Json '{"ok":false,"message":"令牌无效"}' -StatusCode 403
                    continue
                }
                Send-Json -Stream $stream -Json '{"ok":true,"message":"正在关闭"}'
                $running = $false
                continue
            }

            Send-Json -Stream $stream -Json '{"ok":false,"message":"Not Found"}' -StatusCode 404
        } catch {
            try {
                $errJson = ([ordered]@{ ok = $false; message = $_.Exception.Message }) | ConvertTo-Json -Compress
                Send-Json -Stream $stream -Json $errJson -StatusCode 500
            } catch {}
        } finally {
            try { $client.Close() } catch {}
        }
    }
} finally {
    if ($listener) { $listener.Stop() }
    Write-Host '控制台服务已停止。' -ForegroundColor Yellow
}
