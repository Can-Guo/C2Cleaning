#requires -Version 5.1
<#
  生成 HTML 仪表盘快照数据 <repo>/src/ui/dashboard-data.js（v1.3.0 规则库驱动）
  路径约定：位于 <repo>/src/core/build-dashboard.ps1
#>
[CmdletBinding()]
param(
    [switch]$Quiet,
    [switch]$ReturnJson
)

$ErrorActionPreference = 'Continue'
$coreDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($coreDir)) {
    try { $coreDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $coreDir = (Get-Location).Path }
}
$rootDir = Split-Path -Parent (Split-Path -Parent $coreDir)
$rulesDir = Join-Path $rootDir 'rules'
$uiDir = Join-Path $rootDir 'src\ui'
$logsDir = Join-Path $rootDir 'logs'
$historyDir = Join-Path $rootDir 'history'
if (-not (Test-Path -LiteralPath $uiDir)) { New-Item -ItemType Directory -Path $uiDir -Force | Out-Null }
if (-not (Test-Path -LiteralPath $logsDir)) { New-Item -ItemType Directory -Path $logsDir -Force | Out-Null }
if (-not (Test-Path -LiteralPath $historyDir)) { New-Item -ItemType Directory -Path $historyDir -Force | Out-Null }

# 1. 读取配置
$configPath = Join-Path $rootDir 'config.json'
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

# 2. 实时磁盘信息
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
    available = $false; registered = $false; enabled = $false; state = '未知'
    runLevel = ''; lastRun = ''; lastResult = $null; nextRun = ''
    schedule = $schedLabel; registeredDesc = ''; taskPath = "$taskPath$taskName"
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
            if ($trig.CimClass.CimClassName -match 'Daily') { $taskInfo.registeredDesc = "每天 $tb" }
            elseif ($trig.CimClass.CimClassName -match 'Weekly') { $taskInfo.registeredDesc = "每周($($trig.DaysOfWeek)) $tb" }
            else { $taskInfo.registeredDesc = "$tb" }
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
$dismMarker = Join-Path $historyDir 'dism-last-date.txt'
$dismLastDate = ''; $dismDaysAgo = $null; $dismNextInDays = $null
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

# 5. 统计规则包数量 + 从 rules/system.json 加载系统侧目标
$packCount = 0; $ruleCount = 0
if (Test-Path -LiteralPath $rulesDir) {
    foreach ($pf in (Get-ChildItem -LiteralPath $rulesDir -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
        try {
            $pk = [System.IO.File]::ReadAllText($pf.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            $packCount++
            if ($pk.rules) { $ruleCount += @($pk.rules).Count }
            if ($pk.dynamicRules) { $ruleCount += @($pk.dynamicRules).Count }
            if ($pk.targets) { $ruleCount += @($pk.targets).Count }
        } catch {}
    }
}

function Get-DirGBSafe {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -ErrorAction SilentlyContinue)) { return @{ exists = $false; sizeGB = 0.0; note = '当前不存在' } }
    try {
        $sum = 0L
        $items = Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction Stop
        foreach ($f in $items) { $sum += $f.Length }
        return @{ exists = $true; sizeGB = [math]::Round($sum / 1GB, 3); note = '只清内容，保留目录' }
    } catch {
        try {
            $s = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
            if ($null -eq $s) { $s = 0 }
            return @{ exists = $true; sizeGB = [math]::Round($s / 1GB, 3); note = '提权后扫描并清理' }
        } catch {
            return @{ exists = $true; sizeGB = -1.0; note = '提权后清理（受权限保护）' }
        }
    }
}

$systemTargets = New-Object System.Collections.Generic.List[object]
$sysRulePath = Join-Path $rulesDir 'system.json'
if (Test-Path -LiteralPath $sysRulePath) {
    try {
        $sysPack = [System.IO.File]::ReadAllText($sysRulePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($sd in @($sysPack.targets)) {
            $id = [string]$sd.id
            $risk = if ($sd.risk) { [string]$sd.risk } else { 'low' }
            $baseNote = if ($sd.note) { [string]$sd.note } else { '' }
            if ($id -eq 'do') {
                $systemTargets.Add([pscustomobject]@{
                    id = $id; label = [string]$sd.label; path = [string]$sd.path
                    kind = [string]$sd.kind; risk = $risk; exists = $true; sizeGB = -1.0; note = $baseNote
                })
            } elseif ($id -eq 'dism') {
                $systemTargets.Add([pscustomobject]@{
                    id = $id; label = [string]$sd.label; path = [string]$sd.path
                    kind = $(if ($willRunNext) { '本次会执行' } else { '本次跳过' })
                    risk = $risk; exists = $willRunNext; sizeGB = -1.0
                    note = "$dismReason；$baseNote"
                })
            } else {
                $m = Get-DirGBSafe ([string]$sd.path)
                if (-not $m.exists -and [bool]$sd.optionalIfMissing) { continue }
                $finalNote = if ($baseNote) { $baseNote } else { [string]$m.note }
                $systemTargets.Add([pscustomobject]@{
                    id = $id; label = [string]$sd.label; path = [string]$sd.path
                    kind = [string]$sd.kind; risk = $risk; exists = [bool]$m.exists
                    sizeGB = [double]$m.sizeGB; note = $finalNote
                })
            }
        }
    } catch {}
}

# 6. 解析 logs/periodic-cleanup-log.txt
$runs = New-Object System.Collections.Generic.List[object]
$periodicLogPath = Join-Path $logsDir 'periodic-cleanup-log.txt'
if (Test-Path -LiteralPath $periodicLogPath) {
    try {
        $lines = [System.IO.File]::ReadAllLines($periodicLogPath, [System.Text.Encoding]::UTF8)
        $cur = $null
        foreach ($line in $lines) {
            if ($line -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s+==== 定期清理开始 \| 可用 ([\d\.]+) GB \| 管理员=(\w+)') {
                $cur = [ordered]@{
                    startTime = [string]$matches[1]; endTime = [string]$matches[1]
                    freeBefore = [double]$matches[2]; freeAfter = [double]$matches[2]
                    netFreedGB = 0.0; userFreed = 0.0; sysFreed = 0.0
                    userExit = $null; sysExit = $null; dism = '跳过'
                    isAdmin = ($matches[3] -eq 'True'); durationS = 0
                }
            } elseif ($cur -and $line -match '\[用户侧\] 完成\(exit=(-?\d+)\)，释放 ([\d\.\-]+) GB') {
                $cur.userExit = [int]$matches[1]; $cur.userFreed = [double]$matches[2]
            } elseif ($cur -and $line -match '\[系统侧\] 完成\(exit=(-?\d+)\)，DISM=([^（\s]+).*释放 ([\d\.\-]+) GB') {
                $cur.sysExit = [int]$matches[1]; $cur.dism = [string]$matches[2]; $cur.sysFreed = [double]$matches[3]
            } elseif ($cur -and $line -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s+==== 结束 \| 可用 ([\d\.]+) GB（净增 ([\d\.\-]+) GB）\| 用时 (\d+)s') {
                $cur.endTime = [string]$matches[1]; $cur.freeAfter = [double]$matches[2]
                $cur.netFreedGB = [double]$matches[3]; $cur.durationS = [int]$matches[4]
                $runs.Add([pscustomobject]$cur); $cur = $null
            }
        }
    } catch {}
}

# 7. 趋势数据点
$trend = New-Object System.Collections.Generic.List[object]
foreach ($r in $runs) {
    $short = if ($r.endTime.Length -ge 16) { $r.endTime.Substring(5, 11) } else { $r.endTime }
    $trend.Add([pscustomobject]@{
        label = $short; date = $r.endTime; freeGB = $r.freeAfter
        freedGB = $r.netFreedGB; note = "定期运行（DISM=$($r.dism)，$($r.durationS)s）"; kind = 'run'
    })
}
$trend.Add([pscustomobject]@{
    label = '当前'; date = (Get-Date -Format 'yyyy-MM-dd HH:mm'); freeGB = $freeGB
    freedGB = 0; note = '实时磁盘可用空间'; kind = 'now'
})

# 8. 读取 history/ 最近结构化快照
$lastUserRun = $null; $lastDryRun = $null
$urPath = Join-Path $historyDir 'last-user-run.json'
$drPath = Join-Path $historyDir 'last-dryrun.json'
if (Test-Path -LiteralPath $urPath) {
    try { $lastUserRun = [System.IO.File]::ReadAllText($urPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch {}
}
if (Test-Path -LiteralPath $drPath) {
    try { $lastDryRun = [System.IO.File]::ReadAllText($drPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch {}
}

$categoryLabels = [ordered]@{
    temp = '临时与转储'; pkg = '包管理器缓存'; edge = 'Edge 缓存'; chrome = 'Chrome 缓存'
    jianying = '剪映日志/缓存'; doubao = '豆包运行时'; lark = '飞书缓存/沙箱'; wechat = '微信/企微'
    dreamina = '即梦更新/缓存'; editors = '编辑器缓存'; updaters = '应用更新器'; packages = 'UWP 缓存'
    recycle = '回收站'; custom = '自定义目录'; other = '其他日志/包'
}

# 8.1 按本机 C 盘实际存在路径动态探测分类状态（纯 Test-Path，毫秒级）
function Expand-RulePath {
    param([string]$RawPath)
    if ([string]::IsNullOrWhiteSpace($RawPath)) { return '' }
    return [System.Environment]::ExpandEnvironmentVariables($RawPath)
}

$catSizeMap = @{}; $catItemMap = @{}
if ($lastDryRun -and $lastDryRun.items) {
    foreach ($it in @($lastDryRun.items)) {
        $ck = if ($it.category) { [string]$it.category } else { 'other' }
        $catSizeMap[$ck] = [double]($catSizeMap[$ck]) + [double]$it.beforeGB
        $catItemMap[$ck] = [int]($catItemMap[$ck]) + 1
    }
}

$catDetectMap = @{}
$catPathsMap = [ordered]@{}
foreach ($ck in $categoryLabels.Keys) {
    $catDetectMap[$ck] = [ordered]@{ detected = $false; matchedRules = 0; sizeGB = 0.0; itemCount = 0 }
    $catPathsMap[$ck] = New-Object System.Collections.Generic.List[object]
}
$catDetectMap['recycle'].detected = $true
$catDetectMap['recycle'].matchedRules = 1
$catPathsMap['recycle'].Add([pscustomobject]@{ label = '回收站（C:）'; path = 'C:\$Recycle.Bin'; exists = $true; risk = 'low' })

$customRules = New-Object System.Collections.Generic.List[object]
if (Test-Path -LiteralPath $rulesDir) {
    $uPacks = Get-ChildItem -LiteralPath $rulesDir -Filter '*.json' -File -ErrorAction SilentlyContinue |
              Where-Object { $_.Name -ne 'system.json' } | Sort-Object Name
    foreach ($pf in $uPacks) {
        try {
            $pk = [System.IO.File]::ReadAllText($pf.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            foreach ($r in @($pk.rules)) {
                if (-not $r -or -not $r.path) { continue }
                $ck = if ($r.category) { [string]$r.category } else { 'other' }
                if (-not $catDetectMap.Contains($ck)) {
                    $catDetectMap[$ck] = [ordered]@{ detected = $false; matchedRules = 0; sizeGB = 0.0; itemCount = 0 }
                    $catPathsMap[$ck] = New-Object System.Collections.Generic.List[object]
                }
                $exp = Expand-RulePath ([string]$r.path)
                $exists = [bool]($exp -and (Test-Path -LiteralPath $exp -ErrorAction SilentlyContinue))
                $rRisk = if ($r.risk) { [string]$r.risk } else { 'low' }
                if ($pf.Name -eq 'custom.json') {
                    $customRules.Add([pscustomobject]@{
                        id = [string]$r.id; label = [string]$r.label; path = [string]$r.path
                        expandedPath = $exp; risk = $rRisk
                        note = $(if ($r.note) { [string]$r.note } else { '' })
                        exists = $exists
                    })
                }
                if ($exp) {
                    $catPathsMap[$ck].Add([pscustomobject]@{ label = [string]$r.label; path = $exp; exists = $exists; risk = $rRisk })
                }
                if ($exists) {
                    $catDetectMap[$ck].detected = $true
                    $catDetectMap[$ck].matchedRules++
                }
            }
            foreach ($dr in @($pk.dynamicRules)) {
                if (-not $dr -or -not $dr.root) { continue }
                $ck = if ($dr.category) { [string]$dr.category } else { 'other' }
                if (-not $catDetectMap.Contains($ck)) {
                    $catDetectMap[$ck] = [ordered]@{ detected = $false; matchedRules = 0; sizeGB = 0.0; itemCount = 0 }
                    $catPathsMap[$ck] = New-Object System.Collections.Generic.List[object]
                }
                $expRoot = Expand-RulePath ([string]$dr.root)
                $drRisk = if ($dr.risk) { [string]$dr.risk } else { 'low' }
                $drLabel = if ($dr.labelPrefix) { [string]$dr.labelPrefix } else { [string]$dr.id }
                if (-not $expRoot -or -not (Test-Path -LiteralPath $expRoot -ErrorAction SilentlyContinue)) { continue }
                $hit = $false
                switch ([string]$dr.type) {
                    'childDirsMatch' {
                        $rx = [string]$dr.regex
                        $ms = @(Get-ChildItem -LiteralPath $expRoot -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $rx })
                        if ($ms.Count -gt 0) {
                            $hit = $true
                            foreach ($m in $ms) {
                                $catPathsMap[$ck].Add([pscustomobject]@{ label = "$drLabel$($m.Name)"; path = $m.FullName; exists = $true; risk = $drRisk })
                            }
                        }
                    }
                    'packagesSubdirs' {
                        $hit = $true
                        $subs = (@($dr.subdirs) -join ' | ')
                        $catPathsMap[$ck].Add([pscustomobject]@{ label = "$drLabel* ($subs)"; path = (Join-Path $expRoot "*\\{$subs}"); exists = $true; risk = $drRisk })
                    }
                    'profileSubdirs' {
                        foreach ($u in (Get-ChildItem -LiteralPath $expRoot -Directory -Force -ErrorAction SilentlyContinue)) {
                            foreach ($sub in @($dr.subdirs)) {
                                $sp = if ($sub.rel) { Join-Path $u.FullName ([string]$sub.rel) } else { '' }
                                if ($sp -and (Test-Path -LiteralPath $sp -ErrorAction SilentlyContinue)) {
                                    $hit = $true
                                    $sRisk = if ($sub.risk) { [string]$sub.risk } else { $drRisk }
                                    $sLbl = if ($sub.label) { "$($sub.label) ($($u.Name))" } else { "$drLabel ($($u.Name))" }
                                    $catPathsMap[$ck].Add([pscustomobject]@{ label = $sLbl; path = $sp; exists = $true; risk = $sRisk })
                                }
                            }
                        }
                    }
                    'filesGlob' {
                        $flt = [string]$dr.filter
                        $fs = @(Get-ChildItem -LiteralPath $expRoot -Filter $flt -File -ErrorAction SilentlyContinue)
                        if ($fs.Count -gt 0) { $hit = $true }
                        $catPathsMap[$ck].Add([pscustomobject]@{ label = "$drLabel$flt ($($fs.Count) 文件)"; path = (Join-Path $expRoot $flt); exists = ($fs.Count -gt 0); risk = $drRisk })
                    }
                }
                if ($hit) {
                    $catDetectMap[$ck].detected = $true
                    $catDetectMap[$ck].matchedRules++
                }
            }
        } catch {}
    }
}
$catPathsOut = [ordered]@{}
foreach ($ck in @($catPathsMap.Keys)) { $catPathsOut[$ck] = $catPathsMap[$ck].ToArray() }
foreach ($ck in @($catDetectMap.Keys)) {
    if ($catSizeMap.ContainsKey($ck)) {
        $catDetectMap[$ck].sizeGB = [math]::Round([double]$catSizeMap[$ck], 3)
        $catDetectMap[$ck].itemCount = [int]$catItemMap[$ck]
        if ([double]$catSizeMap[$ck] -gt 0) { $catDetectMap[$ck].detected = $true }
    }
}
if ($customRules.Count -gt 0) { $catDetectMap['custom'].detected = $true }

function Read-TailLines {
    param([string]$File, [int]$Count = 60)
    $p = Join-Path $logsDir $File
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
$logUser     = @(Read-TailLines 'cleanup-user-log.txt' 60)
$logSystem   = @(Read-TailLines 'cleanup-system-log.txt' 60)

# 8.5 计算「膨胀归因榜」Growth Diff（对比最近一次与最旧/上周快照）
$growthDiff = $null
$snapPath = Join-Path $historyDir 'growth-snapshots.json'
if (Test-Path -LiteralPath $snapPath) {
    try {
        $rawSnaps = [System.IO.File]::ReadAllText($snapPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $allSnaps = New-Object System.Collections.Generic.List[object]
        foreach ($rs in $rawSnaps) { if ($rs -and $rs.timestamp) { $allSnaps.Add($rs) } }
        if ($allSnaps.Count -ge 2) {
            $latest = $allSnaps[$allSnaps.Count - 1]
            $base = $allSnaps[0]
            try {
                $cutoff = ([datetime]::ParseExact([string]$latest.timestamp, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)).AddDays(-7)
                foreach ($s in $allSnaps) {
                    $st = [datetime]::ParseExact([string]$s.timestamp, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
                    if ($st -ge $cutoff) { $base = $s; break }
                }
            } catch {}
            $diffItems = New-Object System.Collections.Generic.List[object]
            $keys = @{}
            if ($base.items) { foreach ($p in $base.items.PSObject.Properties) { $keys[$p.Name] = $true } }
            if ($latest.items) { foreach ($p in $latest.items.PSObject.Properties) { $keys[$p.Name] = $true } }
            foreach ($k in $keys.Keys) {
                $prev = if ($base.items -and $base.items.PSObject.Properties[$k]) { [double]$base.items.PSObject.Properties[$k].Value } else { 0.0 }
                $curr = if ($latest.items -and $latest.items.PSObject.Properties[$k]) { [double]$latest.items.PSObject.Properties[$k].Value } else { 0.0 }
                $delta = [math]::Round($curr - $prev, 3)
                if ([math]::Abs($delta) -ge 0.005) {
                    $diffItems.Add([pscustomobject]@{
                        label   = [string]$k
                        prevGB  = [math]::Round($prev, 3)
                        currGB  = [math]::Round($curr, 3)
                        deltaGB = $delta
                    })
                }
            }
            $growthDiff = [ordered]@{
                fromTime    = [string]$base.timestamp
                toTime      = [string]$latest.timestamp
                freeDeltaGB = [math]::Round([double]$latest.freeGB - [double]$base.freeGB, 2)
                snapCount   = $allSnaps.Count
                items       = @($diffItems | Sort-Object -Property deltaGB -Descending | Select-Object -First 12)
            }
        }
    } catch {}
}

# 8.6 读取只读「大文件雷达」快照
$radar = $null
$radarPath = Join-Path $historyDir 'last-radar.json'
if (Test-Path -LiteralPath $radarPath) {
    try { $radar = [System.IO.File]::ReadAllText($radarPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch {}
}

# 8.7 读取隔离区批次列表 & 治本迁移体检结果
$nonCDrives = New-Object System.Collections.Generic.List[object]
try {
    foreach ($dv in ([System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' -and $_.Name -notmatch '^C:' } | Sort-Object -Property AvailableFreeSpace -Descending)) {
        $dl = $dv.Name.TrimEnd('\')
        $nonCDrives.Add([pscustomobject]@{
            drive         = $dl
            freeGB        = [math]::Round($dv.AvailableFreeSpace / 1GB, 1)
            totalGB       = [math]::Round($dv.TotalSize / 1GB, 1)
            suggestedPath = (Join-Path $dl 'C2Cleaning_Quarantine')
        })
    }
} catch {}

$qBatches = New-Object System.Collections.Generic.List[object]
$qIndexPath = Join-Path $historyDir 'quarantine-index.json'
if (Test-Path -LiteralPath $qIndexPath) {
    try {
        $rawQ = [System.IO.File]::ReadAllText($qIndexPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($qb in $rawQ) { if ($qb -and $qb.id) { $qBatches.Add($qb) } }
    } catch {}
}

$migration = $null
$migPath = Join-Path $historyDir 'last-migration.json'
if (Test-Path -LiteralPath $migPath) {
    try { $migration = [System.IO.File]::ReadAllText($migPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch {}
}

$leftovers = $null
$loPath = Join-Path $historyDir 'last-leftovers.json'
if (Test-Path -LiteralPath $loPath) {
    try { $leftovers = [System.IO.File]::ReadAllText($loPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch {}
}

$organizer = $null
$orgPath = Join-Path $historyDir 'last-organizer.json'
if (Test-Path -LiteralPath $orgPath) {
    try { $organizer = [System.IO.File]::ReadAllText($orgPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch {}
}

$organizerBatches = New-Object System.Collections.Generic.List[object]
$orgBPath = Join-Path $historyDir 'organizer-batches.json'
if (Test-Path -LiteralPath $orgBPath) {
    try {
        $rawOB = [System.IO.File]::ReadAllText($orgBPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($ob in $rawOB) { if ($ob -and $ob.id) { $organizerBatches.Add($ob) } }
    } catch {}
}

$restorePoints = New-Object System.Collections.Generic.List[object]
$rpPath = Join-Path $historyDir 'restore-points.json'
if (Test-Path -LiteralPath $rpPath) {
    try {
        $nowRp = Get-Date
        $rawRp = [System.IO.File]::ReadAllText($rpPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($rp in $rawRp) {
            if ($rp -and $rp.description -and ([string]$rp.description).StartsWith('[C2Cleaning]')) {
                $rem = 0; $isExp = $false
                try {
                    $expDt = [datetime]::ParseExact([string]$rp.expiresAt, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
                    $rem = [int][math]::Max(0, [math]::Ceiling(($expDt - $nowRp).TotalDays))
                    $isExp = ($expDt -lt $nowRp)
                } catch {}
                $restorePoints.Add([pscustomobject]@{
                    id = [string]$rp.id; sequenceNumber = [int]$rp.sequenceNumber
                    description = [string]$rp.description; createdAt = [string]$rp.createdAt
                    expiresAt = [string]$rp.expiresAt; retentionDays = [int]$rp.retentionDays
                    remainingDays = $rem; expired = $isExp
                })
            }
        }
    } catch {}
}

# 8.9 清理前冲突检测 / 重复大文件 / 空间账本（含 7/30 天反弹） / 反弹归因
$conflicts = $null
$confScript = Join-Path $coreDir 'check-conflicts.ps1'
if (Test-Path -LiteralPath $confScript) {
    try {
        $confJson = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $confScript -Quiet -ReturnJson
        if ($confJson) { $conflicts = ($confJson -join "`n") | ConvertFrom-Json }
    } catch {}
}
if (-not $conflicts) {
    $cfPath = Join-Path $historyDir 'last-conflicts.json'
    if (Test-Path -LiteralPath $cfPath) {
        try { $conflicts = [System.IO.File]::ReadAllText($cfPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch {}
    }
}

$dupes = $null
$dpPath = Join-Path $historyDir 'last-dupes.json'
if (Test-Path -LiteralPath $dpPath) {
    try { $dupes = [System.IO.File]::ReadAllText($dpPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch {}
}

$spaceLedger = New-Object System.Collections.Generic.List[object]
$ledPath = Join-Path $historyDir 'space-ledger.json'
if (Test-Path -LiteralPath $ledPath) {
    try {
        $nowLed = Get-Date
        $rawLed = [System.IO.File]::ReadAllText($ledPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($le in $rawLed) {
            if (-not $le -or -not $le.timestamp) { continue }
            $ageDays = 0; $reboundGB = 0.0
            try {
                $lt = [datetime]::ParseExact([string]$le.timestamp, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
                $ageDays = [int][math]::Max(0, [math]::Floor(($nowLed - $lt).TotalDays))
                $reboundGB = [math]::Round([double]$le.freeAfterGB - $freeGB, 3)
            } catch {}
            $spaceLedger.Add([pscustomobject]@{
                id = [string]$le.id; timestamp = [string]$le.timestamp; scope = [string]$le.scope
                quarantine = [bool]$le.quarantine; freeBeforeGB = [double]$le.freeBeforeGB
                freeAfterGB = [double]$le.freeAfterGB; estimatedGB = [double]$le.estimatedGB
                actualGB = [double]$le.actualGB; gapGB = [double]$le.gapGB
                reasons = @($le.reasons); durationS = [int]$le.durationS
                ageDays = $ageDays; reboundGB = $reboundGB
                windowLabel = $(if ($ageDays -ge 30) { '30d+' } elseif ($ageDays -ge 7) { '7d+' } else { "${ageDays}d" })
            })
        }
    } catch {}
}

# 反弹归因（对比上次非 DryRun 清理快照与最新快照，给出治本建议）
$reboundReport = $null
if (Test-Path -LiteralPath $snapPath) {
    try {
        $rawRs = [System.IO.File]::ReadAllText($snapPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $snList = New-Object System.Collections.Generic.List[object]
        foreach ($s in $rawRs) { if ($s -and $s.timestamp) { $snList.Add($s) } }
        if ($snList.Count -ge 2) {
            $baseSnap = $null
            for ($idx = $snList.Count - 2; $idx -ge 0; $idx--) {
                if ($snList[$idx].dryRun -eq $false) { $baseSnap = $snList[$idx]; break }
            }
            if (-not $baseSnap) { $baseSnap = $snList[0] }
            $lastSnap = $snList[$snList.Count - 1]
            $growList = New-Object System.Collections.Generic.List[object]
            $allKeys = @{}
            if ($baseSnap.items) { foreach ($p in $baseSnap.items.PSObject.Properties) { $allKeys[$p.Name] = $true } }
            if ($lastSnap.items) { foreach ($p in $lastSnap.items.PSObject.Properties) { $allKeys[$p.Name] = $true } }
            foreach ($k in $allKeys.Keys) {
                $pv = if ($baseSnap.items -and $baseSnap.items.PSObject.Properties[$k]) { [double]$baseSnap.items.PSObject.Properties[$k].Value } else { 0.0 }
                $cv = if ($lastSnap.items -and $lastSnap.items.PSObject.Properties[$k]) { [double]$lastSnap.items.PSObject.Properties[$k].Value } else { 0.0 }
                $d = [math]::Round($cv - $pv, 3)
                if ($d -ge 0.01) {
                    $adv = if ($k -match '微信|WeChat|xwechat') { '建议在微信设置 → 文件管理中将保存路径迁移至非 C 盘' }
                           elseif ($k -match '剪映|Jianying') { '建议在剪映全局设置中将缓存目录改到非 C 盘并设置上限' }
                           elseif ($k -match 'Edge|Chrome') { '浏览器缓存属正常增长，可开启定期清理自动回收' }
                           elseif ($k -match 'Temp|更新器|updater') { '临时文件/更新包增长较快，建议启用每周自动清理' }
                           elseif ($k -match 'uv|npm|pnpm|pip') { '建议通过环境变量将包管理器缓存目录迁移到非 C 盘' }
                           else { '建议开启周期性自动清理或在「周期与配置」关注该分类' }
                    $growList.Add([pscustomobject]@{ label = [string]$k; deltaGB = $d; prevGB = [math]::Round($pv, 3); currGB = [math]::Round($cv, 3); advice = $adv })
                }
            }
            $reboundDays = 0
            try {
                $t0 = [datetime]::ParseExact([string]$baseSnap.timestamp, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
                $t1 = [datetime]::ParseExact([string]$lastSnap.timestamp, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
                $reboundDays = [int][math]::Max(0, [math]::Round(($t1 - $t0).TotalDays))
            } catch {}
            $reboundReport = [ordered]@{
                fromTime    = [string]$baseSnap.timestamp
                toTime      = [string]$lastSnap.timestamp
                daysSpan    = $reboundDays
                isFromClean = ($baseSnap.dryRun -eq $false)
                freeDeltaGB = [math]::Round([double]$lastSnap.freeGB - [double]$baseSnap.freeGB, 2)
                topGrowers  = @($growList | Sort-Object -Property deltaGB -Descending | Select-Object -First 6)
            }
        }
    } catch {}
}

$readmePath = Join-Path $rootDir 'README.md'
$readmeText = ''
if (Test-Path -LiteralPath $readmePath) {
    try { $readmeText = [System.IO.File]::ReadAllText($readmePath, [System.Text.Encoding]::UTF8) } catch {}
}
$readmeEnPath = Join-Path $rootDir 'README.en.md'
$readmeEnText = ''
if (Test-Path -LiteralPath $readmeEnPath) {
    try { $readmeEnText = [System.IO.File]::ReadAllText($readmeEnPath, [System.Text.Encoding]::UTF8) } catch {}
}

$changelog = @()
$clPath = Join-Path $rootDir 'CHANGELOG.json'
if (Test-Path -LiteralPath $clPath) {
    try {
        $rawCl = [System.IO.File]::ReadAllText($clPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $clList = New-Object System.Collections.Generic.List[object]
        foreach ($ce in $rawCl) { if ($ce -and $ce.version) { $clList.Add($ce) } }
        $changelog = $clList.ToArray()
    } catch {}
}

$payload = [ordered]@{
    generatedAt       = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    host              = $env:COMPUTERNAME
    user              = $env:USERNAME
    rootDir           = $rootDir
    meta              = [ordered]@{
        name      = 'C2Cleaning'
        version   = '2.3.2'
        repoUrl   = 'https://github.com/Can-Guo/C2Cleaning'
        copyright = '© 2026 Can-Guo'
        license   = 'MIT'
    }
    rulesSummary      = [ordered]@{
        packs = $packCount
        rules = $ruleCount
    }
    growthDiff        = $growthDiff
    radar             = $radar
    quarantineBatches = $qBatches.ToArray()
    nonCDrives        = $nonCDrives.ToArray()
    migration         = $migration
    leftovers         = $leftovers
    organizer         = $organizer
    organizerBatches  = $organizerBatches.ToArray()
    restorePoints     = $restorePoints.ToArray()
    conflicts         = $conflicts
    dupes             = $dupes
    spaceLedger       = $spaceLedger.ToArray()
    rebound           = $reboundReport
    changelog         = $changelog
    readme         = $readmeText
    readmeEn       = $readmeEnText
    disk           = [ordered]@{
        drive = 'C:'; totalGB = $totalGB; usedGB = $usedGB; freeGB = $freeGB
        usedPct = $usedPct; freePct = $freePct; health = $health
    }
    task           = $taskInfo
    dism           = [ordered]@{
        lastDate = $dismLastDate; daysAgo = $dismDaysAgo; everyDays = $dismEveryDays
        thresholdGB = $dismThresholdGB; nextInDays = $dismNextInDays
        willRunNext = $willRunNext; reason = $dismReason
    }
    config         = $cfg
    categoryLabels = $categoryLabels
    categoryStatus = $catDetectMap
    categoryPaths  = $catPathsOut
    customRules    = $customRules.ToArray()
    runs           = $runs.ToArray()
    trend          = $trend.ToArray()
    lastUserRun    = $lastUserRun
    lastDryRun     = $lastDryRun
    systemTargets  = $systemTargets.ToArray()
    logs           = [ordered]@{ periodic = $logPeriodic; user = $logUser; system = $logSystem }
}

$json = $payload | ConvertTo-Json -Depth 7 -Compress
$jsContent = "window.__CLEANUP_DATA__ = $json;`r`n"
$outPath = Join-Path $uiDir 'dashboard-data.js'
[System.IO.File]::WriteAllText($outPath, $jsContent, [System.Text.UTF8Encoding]::new($false))

if (-not $Quiet) {
    Write-Host "已生成仪表盘数据：$outPath（C: 可用 $freeGB GB / $totalGB GB | 规则 $packCount 包 / $ruleCount 条）" -ForegroundColor Green
}
if ($ReturnJson) { return $json }
