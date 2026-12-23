#requires -Version 5.1
<#
  生成 HTML 仪表盘快照数据 dashboard-data.js（供 file:// 静态查看）
  并同时提供系统侧将清理目标的只读预览列表（不删除任何文件）。
  用法：
    powershell -NoProfile -ExecutionPolicy Bypass -File build-dashboard.ps1
    powershell ... -File build-dashboard.ps1 -Quiet
#>
[CmdletBinding()]
param(
    [switch]$Quiet,
    [switch]$ReturnJson
)

$ErrorActionPreference = 'Continue'
$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptDir)) {
    try { $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $scriptDir = (Get-Location).Path }
}

# 1. 读取配置
$configPath = Join-Path $scriptDir 'config.json'
$cfg = [ordered]@{
    version    = 1
    task       = [ordered]@{ path = '\C-Cleanup\'; name = 'C盘定期清理'; enabled = $true; frequency = 'Weekly'; dayOfWeek = 'Sunday'; time = '20:00' }
    theme      = [ordered]@{ accent = 'blue'; mode = 'auto' }
    thresholds = [ordered]@{ warnFreeGB = 12; cautionFreeGB = 20; dismThresholdGB = 20; dismEveryDays = 90; minCleanSizeMB = 5; logMaxKB = 300 }
    categories = [ordered]@{
        temp = $true; pkg = $true; edge = $true; chrome = $true; jianying = $true; doubao = $true
        lark = $true; wechat = $true; dreamina = $true; editors = $true; updaters = $true; packages = $true
        recycle = $true; other = $true
    }
    protectPaths = @()
}
if (Test-Path -LiteralPath $configPath) {
    try {
        $loaded = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($loaded) { $cfg = $loaded }
    } catch {}
}

# 2. 实时磁盘信息（纯 .NET，不依赖 CIM）
$totalGB = 100.0; $freeGB = 0.0; $usedGB = 0.0; $freePct = 0.0; $usedPct = 0.0
try {
    $di = [System.IO.DriveInfo]::new('C')
    $totalGB = [math]::Round($di.TotalSize / 1GB, 2)
    $freeGB = [math]::Round($di.AvailableFreeSpace / 1GB, 2)
    $usedGB = [math]::Round(($di.TotalSize - $di.AvailableFreeSpace) / 1GB, 2)
    if ($totalGB -gt 0) {
        $freePct = [math]::Round(100.0 * $freeGB / $totalGB, 1)
        $usedPct = [math]::Round(100.0 * $usedGB / $totalGB, 1)
    }
} catch {}

$warnGB = 12; $cautionGB = 20; $dismThresholdGB = 20; $dismEveryDays = 90
if ($cfg.thresholds) {
    if ($null -ne $cfg.thresholds.warnFreeGB) { $warnGB = [double]$cfg.thresholds.warnFreeGB }
    if ($null -ne $cfg.thresholds.cautionFreeGB) { $cautionGB = [double]$cfg.thresholds.cautionFreeGB }
    if ($null -ne $cfg.thresholds.dismThresholdGB) { $dismThresholdGB = [double]$cfg.thresholds.dismThresholdGB }
    if ($null -ne $cfg.thresholds.dismEveryDays) { $dismEveryDays = [int]$cfg.thresholds.dismEveryDays }
}
$health = 'healthy'
if ($freeGB -lt $warnGB) { $health = 'danger' }
elseif ($freeGB -lt $cautionGB) { $health = 'warning' }

# 3. 计划任务实时状态
$taskPath = if ($cfg.task -and $cfg.task.path) { [string]$cfg.task.path } else { '\C-Cleanup\' }
$taskName = if ($cfg.task -and $cfg.task.name) { [string]$cfg.task.name } else { 'C盘定期清理' }
$cfgFreq = if ($cfg.task -and $cfg.task.frequency) { [string]$cfg.task.frequency } else { 'Weekly' }
$cfgDay = if ($cfg.task -and $cfg.task.dayOfWeek) { [string]$cfg.task.dayOfWeek } else { 'Sunday' }
$cfgTime = if ($cfg.task -and $cfg.task.time) { [string]$cfg.task.time } else { '20:00' }
$dayMap = @{
    Sunday = '周日'; Monday = '周一'; Tuesday = '周二'; Wednesday = '周三'
    Thursday = '周四'; Friday = '周五'; Saturday = '周六'
}
$schedLabel = if ($cfgFreq -eq 'Daily') { "每天 $cfgTime" } else { "每$($dayMap[$cfgDay]) $cfgTime" }

$taskInfo = [ordered]@{
    available      = $false
    registered     = $false
    enabled        = $false
    state          = '未知'
    runLevel       = ''
    lastRun        = ''
    lastResult     = $null
    nextRun        = ''
    schedule       = $schedLabel
    registeredDesc = ''
    taskPath       = "$taskPath$taskName"
}
try {
    $t = Get-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction Stop
    $taskInfo.available = $true
    if ($t) {
        $taskInfo.registered = $true
        $taskInfo.state = [string]$t.State
        $taskInfo.enabled = [bool]$t.Settings.Enabled
        $taskInfo.runLevel = [string]$t.Principal.RunLevel
        if ($t.Triggers -and $t.Triggers.Count -gt 0) {
            $trig = $t.Triggers[0]
            $tb = if ($trig.StartBoundary) { ([datetime]$trig.StartBoundary).ToString('HH:mm') } else { $cfgTime }
            if ($trig.CimClass.CimClassName -match 'Daily') {
                $taskInfo.registeredDesc = "每天 $tb"
            } elseif ($trig.CimClass.CimClassName -match 'Weekly') {
                $taskInfo.registeredDesc = "每周($($trig.DaysOfWeek)) $tb"
            } else {
                $taskInfo.registeredDesc = "$tb"
            }
        }
        $ti = Get-ScheduledTaskInfo -TaskPath $taskPath -TaskName $taskName -ErrorAction SilentlyContinue
        if ($ti) {
            if ($ti.LastRunTime -and $ti.LastRunTime.Year -gt 2000) { $taskInfo.lastRun = $ti.LastRunTime.ToString('yyyy-MM-dd HH:mm') }
            $taskInfo.lastResult = [int]$ti.LastTaskResult
            if ($ti.NextRunTime -and $ti.NextRunTime.Year -gt 2000) { $taskInfo.nextRun = $ti.NextRunTime.ToString('yyyy-MM-dd HH:mm') }
        }
    }
} catch {
    $taskInfo.available = $false
    $taskInfo.state = '需通过本地控制台读取'
}

# 4. DISM 节流状态
$dismMarker = Join-Path $scriptDir 'dism-last-date.txt'
$dismLastDate = ''
$dismDaysAgo = $null
$dismNextInDays = $null
if (Test-Path -LiteralPath $dismMarker) {
    try {
        $raw = [string]([System.IO.File]::ReadAllText($dismMarker, [System.Text.Encoding]::UTF8)).Trim()
        $dt = [datetime]::ParseExact($raw, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        $dismLastDate = $raw
        $dismDaysAgo = [int][math]::Max(0, [math]::Floor(((Get-Date).Date - $dt.Date).TotalDays))
        $dismNextInDays = [int][math]::Max(0, $dismEveryDays - $dismDaysAgo)
    } catch {}
}

$willRunNext = $false
if ($freeGB -lt $dismThresholdGB) { $willRunNext = $true }
elseif ($null -eq $dismDaysAgo) { $willRunNext = $true }
elseif ([int]$dismDaysAgo -ge [int]$dismEveryDays) { $willRunNext = $true }

$dismReason = if ($freeGB -lt $dismThresholdGB) {
    "可用 $freeGB GB < 阈值 $dismThresholdGB GB"
} elseif ($null -eq $dismDaysAgo) {
    '尚无 DISM 记录'
} elseif ([int]$dismDaysAgo -ge [int]$dismEveryDays) {
    "距上次已 $dismDaysAgo 天 ≥ 周期 $dismEveryDays 天"
} else {
    "跳过（距上次 $dismDaysAgo 天，且可用 ≥ $dismThresholdGB GB）"
}

# 5. 只读生成「系统侧将会清理的清单」（供完整清理前清晰确认）
function Get-DirGBSafe {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -ErrorAction SilentlyContinue)) { return @{ exists = $false; sizeGB = 0.0; note = '当前不存在' } }
    try {
        $sum = 0L
        $items = Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction Stop
        foreach ($f in $items) { $sum += $f.Length }
        return @{ exists = $true; sizeGB = [math]::Round($sum / 1GB, 3); note = '只清内容，保留目录' }
    } catch {
        # 部分系统目录非管理员不可读
        try {
            $s = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
            if ($null -eq $s) { $s = 0 }
            return @{ exists = $true; sizeGB = [math]::Round($s / 1GB, 3); note = '提权后扫描并清理' }
        } catch {
            return @{ exists = $true; sizeGB = -1.0; note = '提权后清理（受权限保护）' }
        }
    }
}

$sysDefs = @(
    @{ label = 'Windows 更新下载缓存'; path = 'C:\Windows\SoftwareDistribution\Download'; kind = '目录内容' },
    @{ label = '系统升级日志 Panther'; path = 'C:\Windows\Panther'; kind = '目录内容' },
    @{ label = 'Windows 系统日志 Logs'; path = 'C:\Windows\Logs'; kind = '目录内容' },
    @{ label = '系统临时目录 Temp'; path = 'C:\Windows\Temp'; kind = '目录内容' },
    @{ label = '错误报告 WER 归档'; path = 'C:\ProgramData\Microsoft\Windows\WER\ReportArchive'; kind = '目录内容' },
    @{ label = '错误报告 WER 队列'; path = 'C:\ProgramData\Microsoft\Windows\WER\ReportQueue'; kind = '目录内容' },
    @{ label = '内核实时转储'; path = 'C:\Windows\LiveKernelReports'; kind = '目录内容' },
    @{ label = '蓝屏小转储 Minidump'; path = 'C:\Windows\Minidump'; kind = '目录内容' },
    @{ label = '回收站（全部 SID）'; path = 'C:\$Recycle.Bin'; kind = '清空内容' },
    @{ label = '升级残留 $WINDOWS.~BT'; path = 'C:\$WINDOWS.~BT'; kind = '整目录' },
    @{ label = '升级残留 $WinREAgent'; path = 'C:\$WinREAgent'; kind = '整目录' },
    @{ label = '升级残留 Windows.old'; path = 'C:\Windows.old'; kind = '整目录' }
)
$systemTargets = New-Object System.Collections.Generic.List[object]
foreach ($sd in $sysDefs) {
    $m = Get-DirGBSafe $sd.path
    if (-not $m.exists -and $sd.path -match '\$WINDOWS|\$WinRE|Windows\.old') { continue }
    $systemTargets.Add([pscustomobject]@{
        label  = [string]$sd.label
        path   = [string]$sd.path
        kind   = [string]$sd.kind
        exists = [bool]$m.exists
        sizeGB = [double]$m.sizeGB
        note   = [string]$m.note
    })
}
$systemTargets.Add([pscustomobject]@{
    label  = '传递优化缓存'
    path   = 'Delete-DeliveryOptimizationCache'
    kind   = '系统命令'
    exists = $true
    sizeGB = -1.0
    note   = '提权后调用系统命令清理'
})
$systemTargets.Add([pscustomobject]@{
    label  = 'DISM 组件库清理 (WinSxS)'
    path   = 'dism.exe /StartComponentCleanup /ResetBase'
    kind   = $(if ($willRunNext) { '本次会执行' } else { '本次跳过' })
    exists = $willRunNext
    sizeGB = -1.0
    note   = [string]$dismReason
})

# 6. 解析 periodic-cleanup-log.txt 历史记录
$runs = New-Object System.Collections.Generic.List[object]
$periodicLogPath = Join-Path $scriptDir 'periodic-cleanup-log.txt'
if (Test-Path -LiteralPath $periodicLogPath) {
    try {
        $lines = [System.IO.File]::ReadAllLines($periodicLogPath, [System.Text.Encoding]::UTF8)
        $cur = $null
        foreach ($line in $lines) {
            if ($line -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s+==== 定期清理开始 \| 可用 ([\d\.]+) GB \| 管理员=(\w+)') {
                $cur = [ordered]@{
                    startTime  = [string]$matches[1]
                    endTime    = [string]$matches[1]
                    freeBefore = [double]$matches[2]
                    freeAfter  = [double]$matches[2]
                    netFreedGB = 0.0
                    userFreed  = 0.0
                    sysFreed   = 0.0
                    userExit   = $null
                    sysExit    = $null
                    dism       = '跳过'
                    isAdmin    = ($matches[3] -eq 'True')
                    durationS  = 0
                }
            } elseif ($cur -and $line -match '\[用户侧\] 完成\(exit=(-?\d+)\)，释放 ([\d\.\-]+) GB') {
                $cur.userExit = [int]$matches[1]
                $cur.userFreed = [double]$matches[2]
            } elseif ($cur -and $line -match '\[系统侧\] 完成\(exit=(-?\d+)\)，DISM=([^（\s]+).*释放 ([\d\.\-]+) GB') {
                $cur.sysExit = [int]$matches[1]
                $cur.dism = [string]$matches[2]
                $cur.sysFreed = [double]$matches[3]
            } elseif ($cur -and $line -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s+==== 结束 \| 可用 ([\d\.]+) GB（净增 ([\d\.\-]+) GB）\| 用时 (\d+)s') {
                $cur.endTime = [string]$matches[1]
                $cur.freeAfter = [double]$matches[2]
                $cur.netFreedGB = [double]$matches[3]
                $cur.durationS = [int]$matches[4]
                $runs.Add([pscustomobject]$cur)
                $cur = $null
            }
        }
    } catch {}
}

# 7. 趋势数据点
$trend = New-Object System.Collections.Generic.List[object]
$trend.Add([pscustomobject]@{ label = '10-27 前'; date = '2026-10-27 02:21'; freeGB = 1.45;  freedGB = 0;     note = '第 1 轮起始'; kind = 'milestone' })
$trend.Add([pscustomobject]@{ label = '10-27 后'; date = '2026-10-27 02:32'; freeGB = 35.35; freedGB = 33.90; note = '关休眠/WU/uv/转储'; kind = 'milestone' })
$trend.Add([pscustomobject]@{ label = '12-23 前'; date = '2026-12-23 22:30'; freeGB = 4.10;  freedGB = 0;     note = '第 2 轮起始（回落）'; kind = 'milestone' })
$trend.Add([pscustomobject]@{ label = '12-23 后'; date = '2026-12-23 22:55'; freeGB = 33.83; freedGB = 29.73; note = 'AppData/WU/DISM'; kind = 'milestone' })
foreach ($r in $runs) {
    $short = if ($r.endTime.Length -ge 16) { $r.endTime.Substring(5, 11) } else { $r.endTime }
    $trend.Add([pscustomobject]@{
        label   = $short
        date    = $r.endTime
        freeGB  = $r.freeAfter
        freedGB = $r.netFreedGB
        note    = "定期运行（DISM=$($r.dism)，$($r.durationS)s）"
        kind    = 'run'
    })
}
$trend.Add([pscustomobject]@{
    label   = '当前'
    date    = (Get-Date -Format 'yyyy-MM-dd HH:mm')
    freeGB  = $freeGB
    freedGB = 0
    note    = '实时磁盘可用空间'
    kind    = 'now'
})

# 8. 读取最近结构化运行 / 预览数据
$lastUserRun = $null
$lastDryRun = $null
$urPath = Join-Path $scriptDir 'last-user-run.json'
$drPath = Join-Path $scriptDir 'last-dryrun.json'
if (Test-Path -LiteralPath $urPath) {
    try { $lastUserRun = [System.IO.File]::ReadAllText($urPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch {}
}
if (Test-Path -LiteralPath $drPath) {
    try { $lastDryRun = [System.IO.File]::ReadAllText($drPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch {}
}

$categoryLabels = [ordered]@{
    temp     = '临时与转储'
    pkg      = '包管理器缓存'
    edge     = 'Edge 缓存'
    chrome   = 'Chrome 缓存'
    jianying = '剪映日志/缓存'
    doubao   = '豆包运行时'
    lark     = '飞书缓存/沙箱'
    wechat   = '微信/企微'
    dreamina = '即梦更新/缓存'
    editors  = '编辑器缓存'
    updaters = '应用更新器'
    packages = 'UWP 缓存'
    recycle  = '回收站'
    other    = '其他日志/包'
}

$round2Breakdown = @(
    [pscustomobject]@{ name = '飞书 SW/沙箱/更新'; gb = 8.54 },
    [pscustomobject]@{ name = '剪映日志与安装包'; gb = 6.20 },
    [pscustomobject]@{ name = 'DISM 组件库'; gb = 2.70 },
    [pscustomobject]@{ name = '各应用更新器'; gb = 2.50 },
    [pscustomobject]@{ name = 'Edge 缓存'; gb = 2.40 },
    [pscustomobject]@{ name = 'Windows 更新/日志/回收站'; gb = 2.23 },
    [pscustomobject]@{ name = '豆包沙箱/热更新'; gb = 1.74 },
    [pscustomobject]@{ name = '即梦/编辑器/其他'; gb = 1.70 },
    [pscustomobject]@{ name = '微信/企微日志缓存'; gb = 1.24 },
    [pscustomobject]@{ name = 'Chrome 缓存'; gb = 0.39 }
)

function Read-TailLines {
    param([string]$File, [int]$Count = 60)
    $p = Join-Path $scriptDir $File
    if (-not (Test-Path -LiteralPath $p -ErrorAction SilentlyContinue)) { return @() }
    try {
        $all = [System.IO.File]::ReadAllLines($p, [System.Text.Encoding]::UTF8)
        if ($all.Length -le $Count) { return [string[]]$all }
        $start = $all.Length - $Count
        $slice = New-Object string[] $Count
        [Array]::Copy($all, $start, $slice, 0, $Count)
        return $slice
    } catch { return @() }
}

$logPeriodic = @(Read-TailLines 'periodic-cleanup-log.txt' 60)
$logUser     = @(Read-TailLines 'cleanup-C-user-log.txt' 60)
$logSystem   = @(Read-TailLines 'elevated-cleanup-log-v2.txt' 60)

$payload = [ordered]@{
    generatedAt     = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    host            = $env:COMPUTERNAME
    user            = $env:USERNAME
    scriptDir       = $scriptDir
    disk            = [ordered]@{
        drive   = 'C:'
        totalGB = $totalGB
        usedGB  = $usedGB
        freeGB  = $freeGB
        usedPct = $usedPct
        freePct = $freePct
        health  = $health
    }
    task            = $taskInfo
    dism            = [ordered]@{
        lastDate    = $dismLastDate
        daysAgo     = $dismDaysAgo
        everyDays   = $dismEveryDays
        thresholdGB = $dismThresholdGB
        nextInDays  = $dismNextInDays
        willRunNext = $willRunNext
        reason      = $dismReason
    }
    config          = $cfg
    categoryLabels  = $categoryLabels
    runs            = $runs.ToArray()
    trend           = $trend.ToArray()
    lastUserRun     = $lastUserRun
    lastDryRun      = $lastDryRun
    systemTargets   = $systemTargets.ToArray()
    round2Breakdown = $round2Breakdown
    logs            = [ordered]@{
        periodic = $logPeriodic
        user     = $logUser
        system   = $logSystem
    }
}

$json = $payload | ConvertTo-Json -Depth 7 -Compress
$jsContent = "window.__CLEANUP_DATA__ = $json;`r`n"
$outPath = Join-Path $scriptDir 'dashboard-data.js'
[System.IO.File]::WriteAllText($outPath, $jsContent, [System.Text.UTF8Encoding]::new($false))

if (-not $Quiet) {
    Write-Host "已生成仪表盘数据：$outPath（C: 可用 $freeGB GB / $totalGB GB）" -ForegroundColor Green
}
if ($ReturnJson) { return $json }
