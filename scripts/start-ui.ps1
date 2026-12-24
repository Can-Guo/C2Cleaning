#requires -Version 5.1
<#
  轻量级 C 盘清理本地 HTML 可视化控制台（零依赖，基于 .NET TcpListener）
  路径约定：位于 <repo>/scripts/start-ui.ps1
  - 仅监听 127.0.0.1，关闭窗口即退出，无后台常驻
  - 随机一次性令牌校验所有 POST 操作
#>
[CmdletBinding()]
param(
    [int]$Port = 18765,
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Continue'
$scriptsDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptsDir)) {
    try { $scriptsDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $scriptsDir = (Get-Location).Path }
}
$rootDir = Split-Path -Parent $scriptsDir
$coreDir = Join-Path $rootDir 'src\core'
$uiDir = Join-Path $rootDir 'src\ui'
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$builder = Join-Path $coreDir 'build-dashboard.ps1'
$configPath = Join-Path $rootDir 'config.json'
$htmlPath = Join-Path $uiDir 'dashboard.html'
$dataJsPath = Join-Path $uiDir 'dashboard-data.js'

if (-not (Test-Path -LiteralPath $htmlPath)) {
    Write-Host "找不到 $htmlPath" -ForegroundColor Red
    exit 1
}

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
        200 { 'OK' }; 400 { 'Bad Request' }; 403 { 'Forbidden' }; 404 { 'Not Found' }; 500 { 'Internal Server Error' }
        default { 'OK' }
    }
}

function Send-HttpResponse {
    param([System.IO.Stream]$Stream, [int]$StatusCode, [string]$ContentType, [byte[]]$Body)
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
    Send-HttpResponse -Stream $Stream -StatusCode $StatusCode -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($Json))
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
                $headerEnd = $i; break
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
            $headers[$lines[$i].Substring(0, $c).Trim().ToLowerInvariant()] = $lines[$i].Substring($c + 1).Trim()
        }
    }
    $contentLen = 0
    if ($headers.ContainsKey('content-length')) { [void][int]::TryParse($headers['content-length'], [ref]$contentLen) }
    $bodyStart = $headerEnd + 4
    $bodyHave = $all.Length - $bodyStart
    $bodyMs = New-Object System.IO.MemoryStream
    if ($bodyHave -gt 0) {
        $take = [math]::Min($bodyHave, $contentLen)
        if ($take -gt 0) { $bodyMs.Write($all, $bodyStart, $take) }
    }
    while ($bodyMs.Length -lt $contentLen) {
        $rem = $contentLen - [int]$bodyMs.Length
        $n = $Stream.Read($buf, 0, [math]::Min($buf.Length, $rem))
        if ($n -le 0) { break }
        $bodyMs.Write($buf, 0, $n)
    }
    return @{ Method = $method; Path = $path; RawTarget = $rawTarget; Headers = $headers; Body = [System.Text.Encoding]::UTF8.GetString($bodyMs.ToArray()) }
}

function Start-LoopbackListener {
    param([int]$PreferredPort)
    try {
        $tl = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $PreferredPort)
        $tl.Start(); return $tl
    } catch {}
    $tl = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $tl.Start(); return $tl
}

$null = Build-StatusJson

$listener = $null
try { $listener = Start-LoopbackListener -PreferredPort $Port } catch {
    Write-Host "无法启动本地控制台：$($_.Exception.Message)" -ForegroundColor Red; exit 1
}
$actualPort = $listener.LocalEndpoint.Port
$openUrl = "http://127.0.0.1:$actualPort/?token=$token"

Write-Host '==============================================================' -ForegroundColor Cyan
Write-Host '      C2Cleaning HTML 可视化控制台已启动（仅限本机访问）' -ForegroundColor Cyan
Write-Host '==============================================================' -ForegroundColor Cyan
Write-Host "  地址：$openUrl" -ForegroundColor Green
Write-Host '  提示：点击网页右上角「⏻」或关闭本窗口即可停止服务。'
Write-Host '        关闭控制台不影响已注册的 Windows 计划任务。'
Write-Host ''

if (-not $NoBrowser) { try { Start-Process $openUrl | Out-Null } catch {} }

$running = $true
try {
    while ($running) {
        $client = $listener.AcceptTcpClient()
        try {
            $client.ReceiveTimeout = 1500; $client.SendTimeout = 10000
            $stream = $client.GetStream()
            $req = Read-HttpRequest -Stream $stream
            if ($null -eq $req) { continue }
            $method = $req.Method; $path = $req.Path

            if ($method -eq 'GET' -and ($path -eq '/' -or $path -eq '/dashboard.html')) {
                Send-HttpResponse -Stream $stream -StatusCode 200 -ContentType 'text/html; charset=utf-8' -Body ([System.IO.File]::ReadAllBytes($htmlPath))
                continue
            }
            if ($method -eq 'GET' -and $path -eq '/dashboard-data.js') {
                $buf = if (Test-Path -LiteralPath $dataJsPath) { [System.IO.File]::ReadAllBytes($dataJsPath) } else { [System.Text.Encoding]::UTF8.GetBytes('window.__CLEANUP_DATA__=null;') }
                Send-HttpResponse -Stream $stream -StatusCode 200 -ContentType 'application/javascript; charset=utf-8' -Body $buf
                continue
            }
            if ($method -eq 'GET' -and $path -eq '/favicon.ico') {
                Send-HttpResponse -Stream $stream -StatusCode 204 -ContentType 'image/x-icon' -Body ([byte[]]@())
                continue
            }
            if ($method -eq 'GET' -and $path -eq '/api/readme') {
                $rmFile = if ($req.RawTarget -match '[?&]lang=en\b') { 'README.en.md' } else { 'README.md' }
                $rmPath = Join-Path $rootDir $rmFile
                if (-not (Test-Path -LiteralPath $rmPath)) { $rmPath = Join-Path $rootDir 'README.md' }
                $rmText = if (Test-Path -LiteralPath $rmPath) { [System.IO.File]::ReadAllText($rmPath, [System.Text.Encoding]::UTF8) } else { '' }
                Send-HttpResponse -Stream $stream -StatusCode 200 -ContentType 'text/markdown; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($rmText))
                continue
            }
            if ($method -eq 'GET' -and $path -match '^/docs/images/([A-Za-z0-9._-]+\.(?:png|jpg|jpeg|webp|svg))$') {
                $imgName = $matches[1]
                $imgPath = Join-Path (Join-Path $rootDir 'docs\images') $imgName
                if (Test-Path -LiteralPath $imgPath) {
                    $ext = [System.IO.Path]::GetExtension($imgName).ToLowerInvariant()
                    $mime = switch ($ext) { '.png'{'image/png'} '.svg'{'image/svg+xml'} '.webp'{'image/webp'} default{'image/jpeg'} }
                    Send-HttpResponse -Stream $stream -StatusCode 200 -ContentType $mime -Body ([System.IO.File]::ReadAllBytes($imgPath))
                } else {
                    Send-Json -Stream $stream -Json '{"ok":false,"message":"Image not found"}' -StatusCode 404
                }
                continue
            }
            if ($method -eq 'GET' -and $path -eq '/api/status') {
                Send-Json -Stream $stream -Json (Build-StatusJson); continue
            }
            if ($method -eq 'POST' -and $path -eq '/api/config') {
                if ($req.Headers['x-cleanup-token'] -ne $token) {
                    Send-Json -Stream $stream -Json '{"ok":false,"message":"令牌无效，请重新从启动器打开控制台。"}' -StatusCode 403; continue
                }
                $parsed = $req.Body | ConvertFrom-Json
                if (-not $parsed -or -not $parsed.thresholds -or -not $parsed.categories) {
                    Send-Json -Stream $stream -Json '{"ok":false,"message":"配置格式不合法"}' -StatusCode 400; continue
                }
                if ($parsed.quarantine -and -not [string]::IsNullOrWhiteSpace([string]$parsed.quarantine.rootDir)) {
                    $qRaw = ([string]$parsed.quarantine.rootDir).Trim().Trim('"')
                    if ($qRaw -notmatch '^([A-Za-z]):\\') {
                        Send-Json -Stream $stream -Json '{"ok":false,"message":"软隔离路径格式不合法，请输入完整路径（如 D:\\C2Cleaning_Quarantine）或留空自动选择"}' -StatusCode 400; continue
                    }
                    $qDrv = $matches[1].ToUpperInvariant()
                    if ($qDrv -eq 'C') {
                        Send-Json -Stream $stream -Json '{"ok":false,"message":"软隔离路径不能设置在 C 盘，请选择 D:/E: 等其他固定磁盘"}' -StatusCode 400; continue
                    }
                    $qDrvRoot = $qDrv + ':\'
                    $isFixed = $false
                    try {
                        $di = [System.IO.DriveInfo]::new($qDrvRoot)
                        $isFixed = ($di.IsReady -and $di.DriveType -eq 'Fixed')
                    } catch {}
                    if (-not $isFixed) {
                        Send-Json -Stream $stream -Json ("{`"ok`":false,`"message`":`"目标盘符 $qDrv`: 不存在或不是就绪的固定磁盘`"}") -StatusCode 400; continue
                    }
                    $parsed.quarantine.rootDir = $qRaw
                }
                if ($parsed.organizer -and -not [string]::IsNullOrWhiteSpace([string]$parsed.organizer.targetDir)) {
                    $oRaw = ([string]$parsed.organizer.targetDir).Trim().Trim('"')
                    if ($oRaw -notmatch '^([A-Za-z]):\\' -or ($matches[1].ToUpperInvariant() -eq 'C')) {
                        Send-Json -Stream $stream -Json '{"ok":false,"message":"归位归档目录必须位于非 C 盘（如 E:\\C2Cleaning_Archive）"}' -StatusCode 400; continue
                    }
                    $parsed.organizer.targetDir = $oRaw
                }
                [System.IO.File]::WriteAllText($configPath, ($parsed | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
                $status = Build-StatusJson
                Send-Json -Stream $stream -Json ("{`"ok`":true,`"message`":`"配置已保存`",`"status`":$status}")
                continue
            }
            if ($method -eq 'POST' -and $path -eq '/api/custom-rule') {
                if ($req.Headers['x-cleanup-token'] -ne $token) {
                    Send-Json -Stream $stream -Json '{"ok":false,"message":"令牌无效，请重新从启动器打开控制台。"}' -StatusCode 403; continue
                }
                $obj = $req.Body | ConvertFrom-Json
                $act = [string]$obj.action
                $rulesDirPath = Join-Path $rootDir 'rules'
                if (-not (Test-Path -LiteralPath $rulesDirPath)) { New-Item -ItemType Directory -Path $rulesDirPath -Force | Out-Null }
                $customPath = Join-Path $rulesDirPath 'custom.json'
                $rulesList = New-Object System.Collections.Generic.List[object]
                if (Test-Path -LiteralPath $customPath) {
                    try {
                        $existing = [System.IO.File]::ReadAllText($customPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                        foreach ($er in @($existing.rules)) { if ($er -and $er.id -and $er.path) { $rulesList.Add($er) } }
                    } catch {}
                }
                $msg = ''; $ok = $true
                if ($act -eq 'add') {
                    $lbl = ([string]$obj.label).Trim()
                    $rawP = ([string]$obj.path).Trim().Trim('"')
                    $risk = ([string]$obj.risk).Trim()
                    if ($risk -notin @('safe','low','caution')) { $risk = 'low' }
                    $note = ([string]$obj.note).Trim()
                    if ([string]::IsNullOrWhiteSpace($lbl) -or [string]::IsNullOrWhiteSpace($rawP)) {
                        Send-Json -Stream $stream -Json '{"ok":false,"message":"请填写显示名称和目录路径"}' -StatusCode 400; continue
                    }
                    $expP = [System.Environment]::ExpandEnvironmentVariables($rawP).TrimEnd('\')
                    if ($expP -notmatch '^[Cc]:\\.+') {
                        Send-Json -Stream $stream -Json '{"ok":false,"message":"路径须位于 C 盘（支持 C:\\... 或 %LOCALAPPDATA%\\...）"}' -StatusCode 400; continue
                    }
                    $blockedRoots = @('C:\','C:\Windows','C:\Windows\System32','C:\Program Files','C:\Program Files (x86)','C:\Users',$env:USERPROFILE.TrimEnd('\'))
                    if ($blockedRoots -contains $expP -or $expP.Length -lt 6) {
                        Send-Json -Stream $stream -Json '{"ok":false,"message":"为保护系统安全，禁止添加系统根目录或用户主目录"}' -StatusCode 400; continue
                    }
                    $dup = $rulesList | Where-Object { ([System.Environment]::ExpandEnvironmentVariables([string]$_.path)).TrimEnd('\') -ieq $expP } | Select-Object -First 1
                    if ($dup) {
                        Send-Json -Stream $stream -Json '{"ok":false,"message":"该目录已在自定义列表中"}' -StatusCode 400; continue
                    }
                    $newId = 'custom-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
                    $rulesList.Add([pscustomobject]@{
                        id = $newId; category = 'custom'; risk = $risk; label = $lbl
                        path = $rawP; kind = '目录内容'; processes = @()
                        note = $(if ($note) { $note } else { '用户自定义目录（仅清内容，保留目录）' })
                    })
                    $msg = "已添加自定义目录：$lbl"
                } elseif ($act -eq 'remove') {
                    $rid = ([string]$obj.id).Trim()
                    $kept = @($rulesList | Where-Object { [string]$_.id -ne $rid })
                    if ($kept.Count -eq $rulesList.Count) {
                        Send-Json -Stream $stream -Json '{"ok":false,"message":"未找到对应的自定义规则"}' -StatusCode 404; continue
                    }
                    $rulesList.Clear()
                    foreach ($kr in $kept) { $rulesList.Add($kr) }
                    $msg = '已移除自定义目录'
                } else {
                    Send-Json -Stream $stream -Json '{"ok":false,"message":"未知操作"}' -StatusCode 400; continue
                }
                $packOut = [ordered]@{
                    pack        = 'custom'
                    description = '用户自定义清理目录（由可视化控制台维护）'
                    rules       = $rulesList.ToArray()
                }
                [System.IO.File]::WriteAllText($customPath, ($packOut | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
                $status = Build-StatusJson
                $resObj = [ordered]@{ ok = $ok; message = $msg; status = ($status | ConvertFrom-Json) }
                Send-Json -Stream $stream -Json ($resObj | ConvertTo-Json -Depth 8 -Compress)
                continue
            }
            if ($method -eq 'POST' -and $path -eq '/api/action') {
                if ($req.Headers['x-cleanup-token'] -ne $token) {
                    Send-Json -Stream $stream -Json '{"ok":false,"message":"令牌无效，请重新从启动器打开控制台。"}' -StatusCode 403; continue
                }
                $obj = $req.Body | ConvertFrom-Json
                $act = [string]$obj.action
                $msg = ''; $ok = $true; $extra = @{}

                switch ($act) {
                    'dryrun' {
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'cleanup-user.ps1') -DryRun | Out-Host
                        $msg = '增量预览扫描完成（DryRun 未删除任何文件）'
                    }
                    'dryrun-full' {
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'cleanup-user.ps1') -DryRun -FullScan | Out-Host
                        $msg = '强制全量预览扫描完成（已更新增量缓存）'
                    }
                    'leftovers-scan' {
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'scan-leftovers.ps1') -Action scan | Out-Host
                        $msg = '卸载残留雷达只读扫描完成'
                    }
                    'leftovers-clean' {
                        $histDir = Join-Path $rootDir 'history'
                        if (-not (Test-Path -LiteralPath $histDir)) { New-Item -ItemType Directory -Path $histDir -Force | Out-Null }
                        $tmpFile = Join-Path $histDir '.tmp-leftovers.json'
                        $mode = if ($obj.mode -in @('quarantine','recycle','permanent')) { [string]$obj.mode } else { 'quarantine' }
                        try {
                            $pathsArr = @($obj.paths)
                            [System.IO.File]::WriteAllText($tmpFile, (ConvertTo-Json -InputObject $pathsArr -Compress), [System.Text.UTF8Encoding]::new($false))
                            $outLines = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'scan-leftovers.ps1') -Action clean -Mode $mode -PathsFile $tmpFile 2>&1
                            $outLines | Out-Host
                            $summaryLine = ($outLines | Where-Object { $_ -match '卸载残留处理完成' } | Select-Object -Last 1)
                            & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'scan-leftovers.ps1') -Action scan | Out-Host
                            $msg = if ($summaryLine) { [string]$summaryLine } else { "卸载残留已执行：$($pathsArr.Count) 项" }
                        } finally {
                            if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
                        }
                    }
                    'organizer-scan' {
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'organize-files.ps1') -Action scan | Out-Host
                        $msg = '「归位」扫描下载与桌面完成（只读）'
                    }
                    'organizer-archive' {
                        $histDir = Join-Path $rootDir 'history'
                        if (-not (Test-Path -LiteralPath $histDir)) { New-Item -ItemType Directory -Path $histDir -Force | Out-Null }
                        $tmpFile = Join-Path $histDir '.tmp-organizer.json'
                        try {
                            $filesArr = @($obj.files)
                            $tRoot = if ($obj.targetRoot) { [string]$obj.targetRoot } else { '' }
                            $dMode = if ($obj.destMode -in @('desktop','user-libs','non-c')) { [string]$obj.destMode } else { 'desktop' }
                            [System.IO.File]::WriteAllText($tmpFile, (ConvertTo-Json -InputObject $filesArr -Compress), [System.Text.UTF8Encoding]::new($false))
                            $oArgs = @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $coreDir 'organize-files.ps1'),'-Action','archive','-DestMode',$dMode,'-FilesFile',$tmpFile)
                            if ($dMode -eq 'non-c' -and $tRoot) { $oArgs += @('-TargetRoot', $tRoot) }
                            $outLines = & $psExe @oArgs 2>&1
                            $outLines | Out-Host
                            $summaryLine = ($outLines | Where-Object { $_ -match '归位完成' } | Select-Object -Last 1)
                            & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'organize-files.ps1') -Action scan | Out-Host
                            $msg = if ($summaryLine) { [string]$summaryLine } else { "已将 $($filesArr.Count) 个文件整理（可随时撤销）" }
                        } catch { $ok = $false; $msg = $_.Exception.Message }
                        finally {
                            if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
                        }
                    }
                    'organizer-clean' {
                        $histDir = Join-Path $rootDir 'history'
                        if (-not (Test-Path -LiteralPath $histDir)) { New-Item -ItemType Directory -Path $histDir -Force | Out-Null }
                        $tmpFile = Join-Path $histDir '.tmp-org-clean.json'
                        $mode = if ($obj.mode -in @('quarantine','recycle','permanent')) { [string]$obj.mode } else { 'quarantine' }
                        try {
                            $filesArr = @($obj.files)
                            [System.IO.File]::WriteAllText($tmpFile, (ConvertTo-Json -InputObject $filesArr -Compress), [System.Text.UTF8Encoding]::new($false))
                            $outLines = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'organize-files.ps1') -Action clean -Mode $mode -FilesFile $tmpFile 2>&1
                            $outLines | Out-Host
                            $summaryLine = ($outLines | Where-Object { $_ -match '桌面整理清理完成' } | Select-Object -Last 1)
                            & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'organize-files.ps1') -Action scan | Out-Host
                            $msg = if ($summaryLine) { [string]$summaryLine } else { "桌面整理已执行：$($filesArr.Count) 个文件" }
                        } catch { $ok = $false; $msg = $_.Exception.Message }
                        finally {
                            if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
                        }
                    }
                    'organizer-undo' {
                        $bid = [string]$obj.batchId
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'organize-files.ps1') -Action undo -BatchId $bid | Out-Host
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'organize-files.ps1') -Action scan | Out-Host
                        $msg = "已撤销归档批次 $bid"
                    }
                    'rp-create' {
                        $rd = if ($obj.retentionDays) { [int]$obj.retentionDays } else { 7 }
                        try {
                            $rpScr = Join-Path $coreDir 'restore-point.ps1'
                            $p = Start-Process -FilePath $psExe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$rpScr`"",'-Action','create','-RetentionDays',"$rd",'-Reason','手动创建')
                            if ($p.ExitCode -eq 0) { $msg = "已创建带 [C2Cleaning] 标记的系统还原点（保留 $rd 天）" }
                            else { $ok = $false; $msg = "还原点创建失败 (exit=$($p.ExitCode))，请确认系统保护已开启或距上次创建已超 24 小时" }
                        } catch { $ok = $false; $msg = "未获得管理员权限或已取消：$($_.Exception.Message)" }
                    }
                    'rp-prune' {
                        $rd = if ($obj.retentionDays) { [int]$obj.retentionDays } else { 7 }
                        try {
                            $rpScr = Join-Path $coreDir 'restore-point.ps1'
                            $p = Start-Process -FilePath $psExe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$rpScr`"",'-Action','prune','-RetentionDays',"$rd")
                            $msg = "已完成过期 [C2Cleaning] 还原点清理 (exit=$($p.ExitCode))"
                        } catch { $ok = $false; $msg = "未获得管理员权限或已取消：$($_.Exception.Message)" }
                    }
                    'radar' {
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'scan-radar.ps1') | Out-Host
                        $msg = '大文件雷达只读扫描完成'
                    }
                    'check-conflicts' {
                        $out = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'check-conflicts.ps1') 2>&1
                        $out | Out-Host
                        $msg = [string]($out | Select-Object -Last 1)
                    }
                    'dupes-scan' {
                        $out = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'scan-dupes.ps1') -Action scan 2>&1
                        $out | Out-Host
                        $msg = [string]($out | Where-Object { $_ -match '重复大文件雷达完成' } | Select-Object -Last 1)
                        if (-not $msg) { $msg = '重复大文件查重扫描完成' }
                    }
                    'dupes-quarantine' {
                        $histDir = Join-Path $rootDir 'history'
                        if (-not (Test-Path -LiteralPath $histDir)) { New-Item -ItemType Directory -Path $histDir -Force | Out-Null }
                        $tmpFile = Join-Path $histDir '.tmp-dupes.json'
                        $mode = if ($obj.mode -in @('quarantine','recycle','permanent')) { [string]$obj.mode } else { 'quarantine' }
                        try {
                            $filesArr = @($obj.files)
                            [System.IO.File]::WriteAllText($tmpFile, (ConvertTo-Json -InputObject $filesArr -Compress), [System.Text.UTF8Encoding]::new($false))
                            $outLines = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'scan-dupes.ps1') -Action clean -Mode $mode -FilesFile $tmpFile 2>&1
                            $outLines | Out-Host
                            $sumLine = ($outLines | Where-Object { $_ -match '重复大文件处理完成' } | Select-Object -Last 1)
                            & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'scan-dupes.ps1') -Action scan | Out-Host
                            $msg = if ($sumLine) { [string]$sumLine } else { "重复大文件已处理：$($filesArr.Count) 项" }
                        } finally {
                            if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
                        }
                    }
                    'radar-delete' {
                        $mode = if ($obj.mode -in @('quarantine','recycle','permanent')) { [string]$obj.mode } elseif ([bool]$obj.permanent) { 'permanent' } else { 'recycle' }
                        $filesArr = @($obj.files)
                        $userRoot = $env:USERPROFILE.TrimEnd('\').ToLowerInvariant() + '\'
                        $doneCnt = 0; $skipCnt = 0; $totalGB = 0.0
                        if ($mode -eq 'recycle') { Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction SilentlyContinue }

                        $histDir = Join-Path $rootDir 'history'
                        if (-not (Test-Path -LiteralPath $histDir)) { New-Item -ItemType Directory -Path $histDir -Force | Out-Null }
                        $qRootDir = ''; $qRetDays = 7
                        if ($mode -eq 'quarantine') {
                            $qCustom = ''
                            if (Test-Path -LiteralPath $configPath) {
                                try {
                                    $cfgQ = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                                    if ($cfgQ.quarantine) {
                                        if ($cfgQ.quarantine.rootDir) { $qCustom = [string]$cfgQ.quarantine.rootDir }
                                        if ($cfgQ.quarantine.retentionDays -and [int]$cfgQ.quarantine.retentionDays -ge 1) { $qRetDays = [int]$cfgQ.quarantine.retentionDays }
                                    }
                                } catch {}
                            }
                            if (-not [string]::IsNullOrWhiteSpace($qCustom) -and $qCustom -match '^([A-Za-z]):\\' -and ($matches[1].ToUpperInvariant() -ne 'C') -and (Test-Path -LiteralPath ($matches[1] + ':\'))) {
                                $qRootDir = $qCustom.Trim().Trim('"')
                            } else {
                                $alt = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' -and $_.Name -notmatch '^C:' } | Sort-Object -Property AvailableFreeSpace -Descending | Select-Object -First 1
                                $qRootDir = if ($alt) { Join-Path ($alt.Name.TrimEnd('\')) 'C2Cleaning_Quarantine' } else { Join-Path $histDir 'quarantine' }
                            }
                        }
                        $batchId = 'radar-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
                        $batchDir = if ($qRootDir) { Join-Path $qRootDir $batchId } else { '' }
                        $movedItems = New-Object System.Collections.Generic.List[object]

                        foreach ($rawF in $filesArr) {
                            $fp = ([string]$rawF).Trim()
                            if ([string]::IsNullOrWhiteSpace($fp) -or -not (Test-Path -LiteralPath $fp -PathType Leaf)) { $skipCnt++; continue }
                            if (-not $fp.ToLowerInvariant().StartsWith($userRoot)) { $skipCnt++; continue }
                            try {
                                $fi = Get-Item -LiteralPath $fp -Force -ErrorAction Stop
                                if (($fi.Attributes -band [System.IO.FileAttributes]::System) -ne 0) { $skipCnt++; continue }
                                if (($fi.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { $skipCnt++; continue }
                                $szGB = [math]::Round($fi.Length / 1GB, 4)
                                if ($mode -eq 'quarantine') {
                                    if (-not (Test-Path -LiteralPath $batchDir)) { New-Item -ItemType Directory -Path $batchDir -Force | Out-Null }
                                    $safeName = ($fi.Name -replace '[^A-Za-z0-9._\-\u4e00-\u9fa5]', '_') + '_' + ([guid]::NewGuid().ToString('N').Substring(0, 4))
                                    $dstPath = Join-Path $batchDir $safeName
                                    Copy-Item -LiteralPath $fp -Destination $dstPath -Force -ErrorAction Stop
                                    Remove-Item -LiteralPath $fp -Force -ErrorAction Stop
                                    $movedItems.Add([pscustomobject]@{
                                        id = "radar:$safeName"; label = "大文件: $($fi.Name)"
                                        originalPath = $fp; quarantinedPath = $dstPath; sizeGB = $szGB
                                    })
                                } elseif ($mode -eq 'recycle') {
                                    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($fp, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
                                } else {
                                    Remove-Item -LiteralPath $fp -Force -ErrorAction Stop
                                }
                                $doneCnt++
                                $totalGB += $szGB
                            } catch { $skipCnt++ }
                        }
                        if ($mode -eq 'quarantine' -and $movedItems.Count -gt 0) {
                            $qIndexPath = Join-Path $histDir 'quarantine-index.json'
                            $batches = New-Object System.Collections.Generic.List[object]
                            if (Test-Path -LiteralPath $qIndexPath) {
                                try {
                                    $rawQ = [System.IO.File]::ReadAllText($qIndexPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                                    foreach ($qb in $rawQ) { if ($qb -and $qb.id) { $batches.Add($qb) } }
                                } catch {}
                            }
                            $batches.Add([pscustomobject]@{
                                id = $batchId; timestamp = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
                                dir = $batchDir; itemCount = $movedItems.Count
                                totalGB = [math]::Round($totalGB, 3); retentionDays = $qRetDays
                                items = $movedItems.ToArray()
                            })
                            [System.IO.File]::WriteAllText($qIndexPath, (ConvertTo-Json -InputObject @($batches.ToArray()) -Depth 6), [System.Text.UTF8Encoding]::new($false))
                        }
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'scan-radar.ps1') | Out-Host
                        $actLbl = switch ($mode) { 'quarantine' { '移入软隔离区' } 'recycle' { '移至回收站' } default { '永久清除（无后悔药）' } }
                        $msg = "已$actLbl $doneCnt 个文件（跳过 $skipCnt 个）"
                    }
                    'migration' {
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'scan-migration.ps1') | Out-Host
                        $msg = '治本迁移体检完成（只读，未改动任何系统设置）'
                    }
                    'quarantine-restore' {
                        $bid = [string]$obj.batchId
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'quarantine.ps1') -Action restore -BatchId $bid | Out-Host
                        $msg = "已恢复隔离批次 $bid"
                    }
                    'quarantine-purge' {
                        $bid = [string]$obj.batchId
                        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $coreDir 'quarantine.ps1') -Action purge -BatchId $bid | Out-Host
                        $msg = "已清空隔离批次 $bid"
                    }
                    'open-folder' {
                        $targetPath = [string]$obj.path
                        if (-not [string]::IsNullOrWhiteSpace($targetPath) -and $targetPath -match '^[A-Za-z]:\\' -and (Test-Path -LiteralPath $targetPath)) {
                            $item = Get-Item -LiteralPath $targetPath -Force -ErrorAction SilentlyContinue
                            if ($item -and -not $item.PSIsContainer) {
                                Start-Process -FilePath 'explorer.exe' -ArgumentList @("/select,`"$targetPath`"") | Out-Null
                            } else {
                                Start-Process -FilePath 'explorer.exe' -ArgumentList @("`"$targetPath`"") | Out-Null
                            }
                            $msg = '已在资源管理器中定位'
                        } else {
                            $ok = $false; $msg = '目标路径不存在或不受支持'
                        }
                    }
                    'clean-user' {
                        $histDir = Join-Path $rootDir 'history'
                        if (-not (Test-Path -LiteralPath $histDir)) { New-Item -ItemType Directory -Path $histDir -Force | Out-Null }
                        $exUserFile = ''
                        $cArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $coreDir 'cleanup-periodic.ps1'), '-UserOnly')
                        if ($obj.excludeUserPaths -and @($obj.excludeUserPaths).Count -gt 0) {
                            $exUserFile = Join-Path $histDir '.tmp-exclude-user.json'
                            [System.IO.File]::WriteAllText($exUserFile, (@($obj.excludeUserPaths) | ConvertTo-Json -Compress), [System.Text.UTF8Encoding]::new($false))
                            $cArgs += @('-ExcludeUserFile', $exUserFile)
                        }
                        if ($obj.skipRecycleBin) { $cArgs += '-SkipRecycleBin' }
                        if ($obj.quarantine) { $cArgs += '-Quarantine' }
                        try {
                            & $psExe @cArgs | Out-Host
                            $skippedCnt = if ($obj.excludeUserPaths) { @($obj.excludeUserPaths).Count } else { 0 }
                            $msg = if ($skippedCnt -gt 0) { "用户侧清理完成（已按勾选跳过 $skippedCnt 项）" } else { '用户侧清理完成' }
                        } finally {
                            if ($exUserFile -and (Test-Path -LiteralPath $exUserFile)) { Remove-Item -LiteralPath $exUserFile -Force -ErrorAction SilentlyContinue }
                        }
                    }
                    'clean-full' {
                        $periodic = Join-Path $coreDir 'cleanup-periodic.ps1'
                        $histDir = Join-Path $rootDir 'history'
                        if (-not (Test-Path -LiteralPath $histDir)) { New-Item -ItemType Directory -Path $histDir -Force | Out-Null }
                        $exUserFile = ''; $exSysFile = ''
                        try {
                            $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$periodic`"")
                            if ($obj.excludeUserPaths -and @($obj.excludeUserPaths).Count -gt 0) {
                                $exUserFile = Join-Path $histDir '.tmp-exclude-user.json'
                                [System.IO.File]::WriteAllText($exUserFile, (@($obj.excludeUserPaths) | ConvertTo-Json -Compress), [System.Text.UTF8Encoding]::new($false))
                                $argList += @('-ExcludeUserFile', "`"$exUserFile`"")
                            }
                            if ($obj.excludeSystemIds -and @($obj.excludeSystemIds).Count -gt 0) {
                                $exSysFile = Join-Path $histDir '.tmp-exclude-sys.json'
                                [System.IO.File]::WriteAllText($exSysFile, (@($obj.excludeSystemIds) | ConvertTo-Json -Compress), [System.Text.UTF8Encoding]::new($false))
                                $argList += @('-ExcludeSystemFile', "`"$exSysFile`"")
                            }
                            if ($obj.skipRecycleBin) { $argList += '-SkipRecycleBin' }
                            if ($obj.quarantine) { $argList += '-Quarantine' }
                            if ($obj.skipRestorePoint) { $argList += '-SkipRestorePoint' }
                            $p = Start-Process -FilePath $psExe -Verb RunAs -Wait -PassThru -ArgumentList $argList
                            if ($p.ExitCode -eq 43) {
                                $ok = $false
                                $extra['rpHardBlock'] = $true
                                $msg = '【L3 强制拦截】本次包含 DISM /ResetBase（不可逆移除更新回滚能力），必须先成功创建系统还原点！已强制中止，不允许跳过。请确认系统保护已开启或等待 24 小时后重试。'
                            } elseif ($p.ExitCode -eq 42) {
                                $ok = $false
                                $extra['needConfirmSkipRP'] = $true
                                $msg = '【L2 提示】系统还原点创建失败，已暂停 L2 系统侧清理（跳过 DISM）。你可以取消（推荐），或明确勾选跳过还原点后继续。'
                            } else {
                                $msg = "完整清理已结束 (exit=$($p.ExitCode))"
                            }
                        } catch { $ok = $false; $msg = "未获得管理员权限或已取消：$($_.Exception.Message)" }
                        finally {
                            if ($exUserFile -and (Test-Path -LiteralPath $exUserFile)) { Remove-Item -LiteralPath $exUserFile -Force -ErrorAction SilentlyContinue }
                            if ($exSysFile -and (Test-Path -LiteralPath $exSysFile)) { Remove-Item -LiteralPath $exSysFile -Force -ErrorAction SilentlyContinue }
                        }
                    }
                    'task-install' {
                        $installer = Join-Path $scriptsDir 'install-task.ps1'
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
                        } catch { $ok = $false; $msg = "未获得管理员权限或已取消：$($_.Exception.Message)" }
                    }
                    'task-uninstall' {
                        $installer = Join-Path $scriptsDir 'install-task.ps1'
                        try {
                            $p = Start-Process -FilePath $psExe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$installer`"", '-Uninstall')
                            $msg = "计划任务已卸载 (exit=$($p.ExitCode))"
                        } catch { $ok = $false; $msg = "未获得管理员权限或已取消：$($_.Exception.Message)" }
                    }
                    default {
                        Send-Json -Stream $stream -Json '{"ok":false,"message":"未知操作"}' -StatusCode 400; continue
                    }
                }

                $status = Build-StatusJson
                $resObj = [ordered]@{ ok = $ok; message = $msg; status = ($status | ConvertFrom-Json) }
                foreach ($ek in $extra.Keys) { $resObj[$ek] = $extra[$ek] }
                Send-Json -Stream $stream -Json ($resObj | ConvertTo-Json -Depth 8 -Compress)
                continue
            }
            if ($method -eq 'POST' -and $path -eq '/api/shutdown') {
                if ($req.Headers['x-cleanup-token'] -ne $token) {
                    Send-Json -Stream $stream -Json '{"ok":false,"message":"令牌无效"}' -StatusCode 403; continue
                }
                Send-Json -Stream $stream -Json '{"ok":true,"message":"正在关闭"}'
                $running = $false; continue
            }

            Send-Json -Stream $stream -Json '{"ok":false,"message":"Not Found"}' -StatusCode 404
        } catch {
            try { Send-Json -Stream $stream -Json (([ordered]@{ ok = $false; message = $_.Exception.Message }) | ConvertTo-Json -Compress) -StatusCode 500 } catch {}
        } finally {
            try { $client.Close() } catch {}
        }
    }
} finally {
    if ($listener) { $listener.Stop() }
    Write-Host '控制台服务已停止。' -ForegroundColor Yellow
}
