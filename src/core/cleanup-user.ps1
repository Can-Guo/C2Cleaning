#requires -Version 5.1
<#
  C 盘用户侧定期清理脚本（无需管理员）—— v1.3.0 规则库驱动版
  路径约定：位于 <repo>/src/core/cleanup-user.ps1
    - 规则：<repo>/rules/*.json（排除 system.json）
    - 配置：<repo>/config.json
    - 日志：<repo>/logs/cleanup-user-log.txt
    - 快照：<repo>/history/last-dryrun.json | last-user-run.json
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$FullScan,
    [string]$ExcludeFile = '',
    [switch]$SkipRecycleBin,
    [switch]$Quarantine
)

$ErrorActionPreference = 'Continue'
$coreDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($coreDir)) {
    try { $coreDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $coreDir = (Get-Location).Path }
}
$rootDir = Split-Path -Parent (Split-Path -Parent $coreDir)
$rulesDir = Join-Path $rootDir 'rules'
$logsDir = Join-Path $rootDir 'logs'
$historyDir = Join-Path $rootDir 'history'
if (-not (Test-Path -LiteralPath $logsDir)) { New-Item -ItemType Directory -Path $logsDir -Force | Out-Null }
if (-not (Test-Path -LiteralPath $historyDir)) { New-Item -ItemType Directory -Path $historyDir -Force | Out-Null }

$configPath = Join-Path $rootDir 'config.json'
$cfg = $null
if (Test-Path -LiteralPath $configPath) {
    try { $cfg = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch { $cfg = $null }
}

$logMaxKB = 300
$minCleanSizeGB = 0.005
$protectPaths = @()
$useQuarantine = [bool]$Quarantine
$qRetentionDays = 7
$qRootCustom = ''
if ($cfg -and $cfg.quarantine) {
    if (-not $PSBoundParameters.ContainsKey('Quarantine') -and $null -ne $cfg.quarantine.enabled) {
        $useQuarantine = [bool]$cfg.quarantine.enabled
    }
    if ($null -ne $cfg.quarantine.retentionDays -and [int]$cfg.quarantine.retentionDays -ge 1) {
        $qRetentionDays = [int]$cfg.quarantine.retentionDays
    }
    if ($cfg.quarantine.rootDir) { $qRootCustom = [string]$cfg.quarantine.rootDir }
}
$qBatchId = (Get-Date -Format 'yyyyMMdd-HHmmss')
$qRootValid = $false
if (-not [string]::IsNullOrWhiteSpace($qRootCustom)) {
    $qTrim = $qRootCustom.Trim().Trim('"')
    if ($qTrim -match '^([A-Za-z]):\\' -and ($matches[1].ToUpperInvariant() -ne 'C')) {
        $drvLetter = $matches[1].ToUpperInvariant() + ':\'
        if (Test-Path -LiteralPath $drvLetter -ErrorAction SilentlyContinue) {
            $qRootCustom = $qTrim
            $qRootValid = $true
        }
    }
}
$qRootDir = if ($qRootValid) { $qRootCustom } else {
    $altDrive = $null
    try {
        $altDrive = [System.IO.DriveInfo]::GetDrives() |
            Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' -and $_.Name -notmatch '^C:' } |
            Sort-Object -Property AvailableFreeSpace -Descending |
            Select-Object -First 1
    } catch {}
    if ($altDrive) { Join-Path ($altDrive.Name.TrimEnd('\')) 'C2Cleaning_Quarantine' } else { Join-Path $historyDir 'quarantine' }
}
$qBatchDir = Join-Path $qRootDir $qBatchId
$qMovedItems = New-Object System.Collections.Generic.List[object]

function Move-ToQuarantine {
    param([string]$SourcePath, [string]$ItemId, [string]$Label, [double]$SizeGB)
    try {
        if (-not (Test-Path -LiteralPath $qBatchDir)) { New-Item -ItemType Directory -Path $qBatchDir -Force | Out-Null }
        $safeName = ($ItemId -replace '[^A-Za-z0-9._-]', '_')
        if ([string]::IsNullOrWhiteSpace($safeName)) { $safeName = [guid]::NewGuid().ToString('N').Substring(0, 8) }
        $destPath = Join-Path $qBatchDir $safeName
        $srcItem = Get-Item -LiteralPath $SourcePath -Force -ErrorAction Stop
        $srcRoot = [System.IO.Path]::GetPathRoot($SourcePath).ToLowerInvariant()
        $dstRoot = [System.IO.Path]::GetPathRoot($destPath).ToLowerInvariant()
        if ($srcItem.PSIsContainer) {
            New-Item -ItemType Directory -Path $destPath -Force | Out-Null
            Get-ChildItem -LiteralPath $SourcePath -Force -ErrorAction SilentlyContinue | ForEach-Object {
                $childDst = Join-Path $destPath $_.Name
                if ($srcRoot -eq $dstRoot) {
                    Move-Item -LiteralPath $_.FullName -Destination $childDst -Force -ErrorAction SilentlyContinue
                } else {
                    Copy-Item -LiteralPath $_.FullName -Destination $childDst -Recurse -Force -ErrorAction SilentlyContinue
                    Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
        } else {
            if ($srcRoot -eq $dstRoot) {
                Move-Item -LiteralPath $SourcePath -Destination $destPath -Force -ErrorAction Stop
            } else {
                Copy-Item -LiteralPath $SourcePath -Destination $destPath -Force -ErrorAction Stop
                Remove-Item -LiteralPath $SourcePath -Force -ErrorAction Stop
            }
        }
        $qMovedItems.Add([pscustomobject]@{
            id = $ItemId; label = $Label; originalPath = $SourcePath; quarantinedPath = $destPath; sizeGB = $SizeGB
        })
        return $true
    } catch {
        return $false
    }
}
if ($cfg -and $cfg.thresholds) {
    if ($null -ne $cfg.thresholds.logMaxKB -and [int]$cfg.thresholds.logMaxKB -ge 50) { $logMaxKB = [int]$cfg.thresholds.logMaxKB }
    if ($null -ne $cfg.thresholds.minCleanSizeMB -and [double]$cfg.thresholds.minCleanSizeMB -ge 0) { $minCleanSizeGB = [double]$cfg.thresholds.minCleanSizeMB / 1024.0 }
}
if ($cfg -and $cfg.protectPaths) {
    $protectPaths = @($cfg.protectPaths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { [string]$_ })
}

$excludeExact = @{}
if (-not [string]::IsNullOrWhiteSpace($ExcludeFile) -and (Test-Path -LiteralPath $ExcludeFile)) {
    try {
        $exList = [System.IO.File]::ReadAllText($ExcludeFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($ep in @($exList)) {
            if (-not [string]::IsNullOrWhiteSpace($ep)) { $excludeExact[([string]$ep).ToLowerInvariant()] = $true }
        }
    } catch {}
}

function Test-CategoryEnabled {
    param([string]$Category)
    if (-not $cfg -or -not $cfg.categories) { return $true }
    $prop = $cfg.categories.PSObject.Properties[$Category]
    if ($null -eq $prop) { return $true }
    return [bool]$prop.Value
}

function Test-PathProtected {
    param([string]$Path)
    foreach ($p in $protectPaths) {
        if ($Path.IndexOf($p, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    }
    return $false
}

function Test-PathExcluded {
    param([string]$Path)
    if ($excludeExact.Count -eq 0) { return $false }
    return $excludeExact.ContainsKey($Path.ToLowerInvariant())
}

function Expand-RulePath {
    param([string]$RawPath)
    if ([string]::IsNullOrWhiteSpace($RawPath)) { return '' }
    return [System.Environment]::ExpandEnvironmentVariables($RawPath)
}

function Get-FreeGB {
    try {
        $di = [System.IO.DriveInfo]::new('C')
        return [math]::Round($di.AvailableFreeSpace / 1GB, 3)
    } catch { return 0 }
}

$scanCachePath = Join-Path $historyDir 'scan-cache.json'
$scanCache = @{}
$prevScanMs = $null
if (Test-Path -LiteralPath $scanCachePath) {
    try {
        $rawCache = [System.IO.File]::ReadAllText($scanCachePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($rawCache -and $null -ne $rawCache.lastDurationMs) { $prevScanMs = [int]$rawCache.lastDurationMs }
        if ($rawCache -and $rawCache.dirs) {
            foreach ($prop in $rawCache.dirs.PSObject.Properties) {
                $scanCache[$prop.Name.ToLowerInvariant()] = $prop.Value
            }
        }
    } catch {}
}
$newCacheDirs = @{}
$cacheHits = 0; $cacheMisses = 0

function Get-DirSignature {
    param([string]$Path)
    try {
        $di = [System.IO.DirectoryInfo]::new($Path)
        $cnt = 0; $maxTick = $di.LastWriteTimeUtc.Ticks
        foreach ($e in $di.EnumerateFileSystemInfos()) {
            $cnt++
            if ($e.LastWriteTimeUtc.Ticks -gt $maxTick) { $maxTick = $e.LastWriteTimeUtc.Ticks }
            if ($cnt -ge 200) { break }
        }
        return "$($di.LastWriteTimeUtc.Ticks)|$cnt|$maxTick"
    } catch { return '' }
}

function SzGB {
    param([string]$Path, [switch]$UseCache)
    if (-not (Test-Path -LiteralPath $Path -ErrorAction SilentlyContinue)) { return 0 }
    $key = $Path.ToLowerInvariant()
    $sig = Get-DirSignature -Path $Path
    if ($UseCache -and (-not $FullScan) -and $sig -and $scanCache.ContainsKey($key)) {
        $entry = $scanCache[$key]
        if ($entry -and ([string]$entry.sig -eq $sig) -and ($null -ne $entry.sizeGB)) {
            $script:cacheHits++
            $newCacheDirs[$key] = [ordered]@{ sig = $sig; sizeGB = [double]$entry.sizeGB }
            return [double]$entry.sizeGB
        }
    }
    try {
        $s = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        if ($null -eq $s) { $s = 0 }
        $gb = [math]::Round($s / 1GB, 3)
        if ($DryRun -and $sig) {
            $script:cacheMisses++
            $newCacheDirs[$key] = [ordered]@{ sig = $sig; sizeGB = $gb }
        }
        return $gb
    } catch { return 0 }
}

function SzGB_UnusedOld {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -ErrorAction SilentlyContinue)) { return 0 }
    try {
        $s = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue |
              Measure-Object -Property Length -Sum).Sum
        if ($null -eq $s) { return 0 }
        return [math]::Round($s / 1GB, 3)
    } catch { return 0 }
}

# 一次性缓存当前运行中的进程名（大小写不敏感集合，毫秒级）
$runningProcSet = @{}
try {
    foreach ($proc in (Get-Process -ErrorAction SilentlyContinue)) {
        if ($proc.ProcessName) { $runningProcSet[$proc.ProcessName.ToLowerInvariant()] = $proc.ProcessName }
    }
} catch {}

function Get-ActiveLocks {
    param([string[]]$ProcNames)
    if (-not $ProcNames -or $ProcNames.Count -eq 0) { return @() }
    $hits = New-Object System.Collections.Generic.List[string]
    $dedup = @{}
    foreach ($pn in $ProcNames) {
        if ([string]::IsNullOrWhiteSpace($pn)) { continue }
        $key = $pn.ToLowerInvariant()
        if ($runningProcSet.ContainsKey($key) -and -not $dedup.ContainsKey($key)) {
            $dedup[$key] = $true
            $hits.Add([string]$runningProcSet[$key])
        }
    }
    return $hits.ToArray()
}

$logPath = Join-Path $logsDir 'cleanup-user-log.txt'
if (Test-Path -LiteralPath $logPath) {
    try {
        if ((Get-Item -LiteralPath $logPath).Length -gt ($logMaxKB * 1KB)) {
            Move-Item -LiteralPath $logPath -Destination ($logPath + '.old') -Force -ErrorAction SilentlyContinue
        }
    } catch {}
}

function Write-Log {
    param([string]$M)
    $l = "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $M
    Write-Host $l
    try { Add-Content -LiteralPath $logPath -Value $l -Encoding UTF8 } catch {}
}

# 动态加载 rules/*.json（排除 system.json）
$dirTargets = New-Object System.Collections.Generic.List[object]
$fileRules = New-Object System.Collections.Generic.List[object]
$loadedPacks = 0

if (Test-Path -LiteralPath $rulesDir) {
    $packFiles = Get-ChildItem -LiteralPath $rulesDir -Filter '*.json' -File -ErrorAction SilentlyContinue |
                 Where-Object { $_.Name -ne 'system.json' } | Sort-Object Name
    foreach ($pf in $packFiles) {
        try {
            $pack = [System.IO.File]::ReadAllText($pf.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            $loadedPacks++
            foreach ($r in @($pack.rules)) {
                if (-not $r -or -not $r.path) { continue }
                $procs = if ($r.processes) { @($r.processes | ForEach-Object { [string]$_ }) } else { @() }
                $dirTargets.Add(@{
                    Id        = [string]$r.id
                    Category  = [string]$r.category
                    Risk      = $(if ($r.risk) { [string]$r.risk } else { 'low' })
                    Label     = [string]$r.label
                    Path      = (Expand-RulePath ([string]$r.path))
                    Kind      = $(if ($r.kind) { [string]$r.kind } else { '目录内容' })
                    Processes = $procs
                    Note      = $(if ($r.note) { [string]$r.note } else { '' })
                })
            }
            foreach ($dr in @($pack.dynamicRules)) {
                if (-not $dr -or -not $dr.type -or -not $dr.root) { continue }
                $rootPath = Expand-RulePath ([string]$dr.root)
                $procs = if ($dr.processes) { @($dr.processes | ForEach-Object { [string]$_ }) } else { @() }
                $baseRisk = if ($dr.risk) { [string]$dr.risk } else { 'low' }
                $baseNote = if ($dr.note) { [string]$dr.note } else { '' }
                switch ([string]$dr.type) {
                    'childDirsMatch' {
                        if (Test-Path -LiteralPath $rootPath -ErrorAction SilentlyContinue) {
                            $rx = [string]$dr.regex
                            $pfx = [string]$dr.labelPrefix
                            foreach ($u in (Get-ChildItem -LiteralPath $rootPath -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $rx })) {
                                $dirTargets.Add(@{
                                    Id = "$($dr.id):$($u.Name)"; Category = [string]$dr.category; Risk = $baseRisk
                                    Label = "$pfx$($u.Name)"; Path = $u.FullName; Kind = '目录内容'
                                    Processes = $procs; Note = $baseNote
                                })
                            }
                        }
                    }
                    'packagesSubdirs' {
                        if (Test-Path -LiteralPath $rootPath -ErrorAction SilentlyContinue) {
                            $pfx = [string]$dr.labelPrefix
                            foreach ($pkg in (Get-ChildItem -LiteralPath $rootPath -Directory -Force -ErrorAction SilentlyContinue)) {
                                foreach ($sub in @($dr.subdirs)) {
                                    $dirTargets.Add(@{
                                        Id = "$($dr.id):$($pkg.Name):$sub"; Category = [string]$dr.category; Risk = $baseRisk
                                        Label = "$pfx$($pkg.Name)\$sub"; Path = (Join-Path $pkg.FullName ([string]$sub)); Kind = '目录内容'
                                        Processes = $procs; Note = $baseNote
                                    })
                                }
                            }
                        }
                    }
                    'profileSubdirs' {
                        if (Test-Path -LiteralPath $rootPath -ErrorAction SilentlyContinue) {
                            foreach ($u in (Get-ChildItem -LiteralPath $rootPath -Directory -Force -ErrorAction SilentlyContinue)) {
                                foreach ($sub in @($dr.subdirs)) {
                                    $subRisk = if ($sub.risk) { [string]$sub.risk } else { $baseRisk }
                                    $subNote = if ($sub.note) { [string]$sub.note } else { $baseNote }
                                    $dirTargets.Add(@{
                                        Id = "$($dr.id):$($u.Name):$($sub.rel)"; Category = [string]$dr.category; Risk = $subRisk
                                        Label = "$($sub.label) ($($u.Name))"; Path = (Join-Path $u.FullName ([string]$sub.rel)); Kind = '目录内容'
                                        Processes = $procs; Note = $subNote
                                    })
                                }
                            }
                        }
                    }
                    'filesGlob' {
                        $fileRules.Add(@{
                            Id = [string]$dr.id; Category = [string]$dr.category; Risk = $baseRisk
                            Root = $rootPath; Filter = [string]$dr.filter; LabelPrefix = [string]$dr.labelPrefix
                            Processes = $procs; Note = $baseNote
                        })
                    }
                }
            }
        } catch {
            Write-Log "[警告] 规则包加载失败：$($pf.Name) - $($_.Exception.Message)"
        }
    }
} else {
    Write-Log "[错误] 未找到规则目录：$rulesDir"
}

$started = Get-Date
$freeStart = Get-FreeGB
Write-Log "==== 用户侧清理开始 | DryRun=$DryRun | 规则包=$loadedPacks | 候选=$($dirTargets.Count) | 可用 $freeStart GB | 用户 $env:USERNAME ===="

$total = 0.0
$seen = @{}
$items = New-Object System.Collections.Generic.List[object]
$globalLocks = @{}

function Register-GlobalLocks {
    param([string[]]$Procs)
    foreach ($p in $Procs) {
        if (-not [string]::IsNullOrWhiteSpace($p)) { $globalLocks[$p.ToLowerInvariant()] = $p }
    }
}

function Invoke-ContentClean {
    param($Target)
    $Path = $Target.Path
    $Category = $Target.Category
    if (-not (Test-CategoryEnabled $Category)) { return 0 }
    if (Test-PathProtected $Path) { return 0 }
    if (Test-PathExcluded $Path) {
        Write-Log "[跳过] 本次已取消勾选：$Path"
        return 0
    }
    if (-not (Test-Path -LiteralPath $Path -ErrorAction SilentlyContinue)) { return 0 }
    if ($seen.ContainsKey($Path)) { return 0 }
    $seen[$Path] = $true

    $sz = SzGB $Path -UseCache:$DryRun
    if ($sz -lt $minCleanSizeGB) { return 0 }

    $activeProcs = @(Get-ActiveLocks $Target.Processes)
    Register-GlobalLocks $activeProcs

    if ($DryRun) {
        $lockTag = if ($activeProcs.Count -gt 0) { " [运行中: $($activeProcs -join ',')]" } else { '' }
        Write-Log ("[DRY] {0,8:N3} GB  {1}{2}" -f $sz, $Path, $lockTag)
        $items.Add([pscustomobject]@{
            id = $Target.Id; category = $Category; risk = $Target.Risk
            label = $Target.Label; path = $Path; kind = $Target.Kind
            note = $Target.Note; runningProcs = $activeProcs; lockedHint = ''
            beforeGB = $sz; freedGB = 0; afterGB = $sz
        })
        return $sz
    }

    if ($useQuarantine -and -not $DryRun) {
        $null = Move-ToQuarantine -SourcePath $Path -ItemId $Target.Id -Label $Target.Label -SizeGB $sz
    } else {
        Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
    $after = SzGB $Path
    $freed = [math]::Round($sz - $after, 3)
    if ($freed -lt 0) { $freed = 0 }
    $hint = ''
    if ($after -gt 0.005) {
        if ($activeProcs.Count -gt 0) {
            $hint = "可能被 $($activeProcs -join '/') 占用，关闭后重跑可释放剩余 $after GB"
            Write-Log ("[{0,6:N3} GB] {1}  (剩余 {2:N3} GB) -> {3}" -f $freed, $Path, $after, $hint)
        } else {
            $hint = "仍有 $after GB 被系统或其他进程占用，已安全跳过"
            Write-Log ("[{0,6:N3} GB] {1}  (剩余 {2:N3} GB)" -f $freed, $Path, $after)
        }
    } else {
        Write-Log ("[{0,6:N3} GB] {1}  (剩余 {2:N3} GB)" -f $freed, $Path, $after)
    }
    $items.Add([pscustomobject]@{
        id = $Target.Id; category = $Category; risk = $Target.Risk
        label = $Target.Label; path = $Path; kind = $Target.Kind
        note = $Target.Note; runningProcs = $activeProcs; lockedHint = $hint
        beforeGB = $sz; freedGB = $freed; afterGB = $after
    })
    return $freed
}

foreach ($t in $dirTargets) {
    $r = Invoke-ContentClean -Target $t
    if ($r) { $total += $r }
}

foreach ($fr in $fileRules) {
    if (-not (Test-CategoryEnabled $fr.Category)) { continue }
    if (-not (Test-Path -LiteralPath $fr.Root -ErrorAction SilentlyContinue)) { continue }
    if (Test-PathProtected $fr.Root) { continue }
    $activeProcs = @(Get-ActiveLocks $fr.Processes)
    foreach ($f in (Get-ChildItem -LiteralPath $fr.Root -Force -File -Filter $fr.Filter -ErrorAction SilentlyContinue)) {
        if (Test-PathProtected $f.FullName) { continue }
        if (Test-PathExcluded $f.FullName) { Write-Log "[跳过] 本次已取消勾选：$($f.FullName)"; continue }
        $sz = [math]::Round($f.Length / 1GB, 3)
        Register-GlobalLocks $activeProcs
        if ($DryRun) {
            Write-Log ("[DRY] {0,8:N3} GB  {1}" -f $sz, $f.FullName)
            $total += $sz
            $items.Add([pscustomobject]@{
                id = "$($fr.Id):$($f.Name)"; category = $fr.Category; risk = $fr.Risk
                label = "$($fr.LabelPrefix)$($f.Name)"; path = $f.FullName; kind = '文件'
                note = $fr.Note; runningProcs = $activeProcs; lockedHint = ''
                beforeGB = $sz; freedGB = 0; afterGB = $sz
            })
            continue
        }
        try {
            Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
            $total += $sz
            Write-Log ("[{0,6:N3} GB] {1}" -f $sz, $f.FullName)
            $items.Add([pscustomobject]@{
                id = "$($fr.Id):$($f.Name)"; category = $fr.Category; risk = $fr.Risk
                label = "$($fr.LabelPrefix)$($f.Name)"; path = $f.FullName; kind = '文件'
                note = $fr.Note; runningProcs = $activeProcs; lockedHint = ''
                beforeGB = $sz; freedGB = $sz; afterGB = 0
            })
        } catch {
            $hint = if ($activeProcs.Count -gt 0) { "可能被 $($activeProcs -join '/') 占用" } else { '文件被占用，已跳过' }
            Write-Log "[跳过] $($f.FullName) -> $hint"
        }
    }
}

if ((-not $DryRun) -and (-not $SkipRecycleBin) -and (Test-CategoryEnabled 'recycle')) {
    try { Clear-RecycleBin -Force -DriveLetter C -ErrorAction SilentlyContinue } catch {}
}

# 保存隔离批次索引并自动清理过期隔离批次
if (-not $DryRun) {
    if ($useQuarantine -and $qMovedItems.Count -gt 0) {
        try {
            $qIndexPath = Join-Path $historyDir 'quarantine-index.json'
            $qList = New-Object System.Collections.Generic.List[object]
            if (Test-Path -LiteralPath $qIndexPath) {
                $rawQ = [System.IO.File]::ReadAllText($qIndexPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                foreach ($qb in $rawQ) { if ($qb -and $qb.id) { $qList.Add($qb) } }
            }
            $qSum = [math]::Round((($qMovedItems | Measure-Object -Property sizeGB -Sum).Sum), 3)
            $qList.Add([pscustomobject]@{
                id        = $qBatchId
                timestamp = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
                dir       = $qBatchDir
                itemCount = $qMovedItems.Count
                totalGB   = $qSum
                items     = $qMovedItems.ToArray()
            })
            [System.IO.File]::WriteAllText($qIndexPath, (ConvertTo-Json -InputObject @($qList.ToArray()) -Depth 6), [System.Text.UTF8Encoding]::new($false))
            Write-Log "[隔离区] 已将 $($qMovedItems.Count) 项移入软隔离：$qBatchDir（保留 $qRetentionDays 天可恢复）"
        } catch {}
    }
    $qMgr = Join-Path $coreDir 'quarantine.ps1'
    if (Test-Path -LiteralPath $qMgr) {
        try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $qMgr -Action purge-expired -RetentionDays $qRetentionDays -Quiet | Out-Null } catch {}
    }
}

$afterGB = Get-FreeGB
$elapsedMs = [int][math]::Round(((Get-Date) - $started).TotalMilliseconds, 0)
$elapsedSec = [math]::Round($elapsedMs / 1000.0, 2)
$totalRounded = [math]::Round($total, 3)
$activeLockList = @($globalLocks.Values | Sort-Object)
$scanMode = if ($DryRun) { if ($FullScan) { 'full' } else { 'incremental' } } else { 'clean' }

if ($DryRun) {
    try {
        $cacheObj = [ordered]@{
            updatedAt      = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            lastDurationMs = $elapsedMs
            scanMode       = $scanMode
            dirs           = $newCacheDirs
        }
        [System.IO.File]::WriteAllText($scanCachePath, ($cacheObj | ConvertTo-Json -Depth 4 -Compress), [System.Text.UTF8Encoding]::new($false))
    } catch {}
}

$summaryObj = [ordered]@{
    timestamp      = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    dryRun         = [bool]$DryRun
    scanMode       = $scanMode
    rulePacks      = $loadedPacks
    freeBefore     = $freeStart
    freeAfter      = $afterGB
    totalGB        = $totalRounded
    elapsedSec     = $elapsedSec
    durationMs     = $elapsedMs
    prevDurationMs = $prevScanMs
    cacheHits      = $cacheHits
    cacheMisses    = $cacheMisses
    itemCount      = $items.Count
    activeLocks    = $activeLockList
    items          = @($items | Sort-Object -Property beforeGB -Descending)
}
$jsonFile = Join-Path $historyDir ($(if ($DryRun) { 'last-dryrun.json' } else { 'last-user-run.json' }))
try {
    [System.IO.File]::WriteAllText($jsonFile, ($summaryObj | ConvertTo-Json -Depth 5), [System.Text.UTF8Encoding]::new($false))
} catch {}

# 追加轻量膨胀快照 history/growth-snapshots.json（保留最近 14 条，供「本周膨胀榜」Growth Diff 使用）
try {
    $snapPath = Join-Path $historyDir 'growth-snapshots.json'
    $snaps = New-Object System.Collections.Generic.List[object]
    if (Test-Path -LiteralPath $snapPath) {
        $existing = [System.IO.File]::ReadAllText($snapPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($e in @($existing)) { if ($e -and $e.timestamp) { $snaps.Add($e) } }
    }
    $catMap = @{}
    foreach ($it in $items) {
        $k = [string]$it.label
        $v = [double]$it.beforeGB
        if ($catMap.ContainsKey($k)) { $catMap[$k] = [math]::Round($catMap[$k] + $v, 3) }
        else { $catMap[$k] = [math]::Round($v, 3) }
    }
    $snapEntry = [ordered]@{
        timestamp = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        freeGB    = $freeStart
        totalGB   = $totalRounded
        dryRun    = [bool]$DryRun
        items     = $catMap
    }
    $snaps.Add([pscustomobject]$snapEntry)
    $keep = if ($snaps.Count -gt 14) { @($snaps | Select-Object -Last 14) } else { $snaps.ToArray() }
    [System.IO.File]::WriteAllText($snapPath, (ConvertTo-Json -InputObject @($keep) -Depth 5), [System.Text.UTF8Encoding]::new($false))
} catch {}

if ($DryRun) {
    $lockNote = if ($activeLockList.Count -gt 0) { " | 检测到运行中进程: $($activeLockList -join ', ')" } else { '' }
    $cacheNote = if ($scanMode -eq 'incremental') { " | 增量缓存命中 $cacheHits/$($cacheHits + $cacheMisses)" } else { ' | 全量重扫' }
    Write-Log "==== 预览完成 | 预计可释放合计 $totalRounded GB | 命中 $($items.Count) 项 | 耗时 ${elapsedMs}ms$cacheNote$lockNote | 当前可用 $afterGB GB ===="
    Write-Log "（DryRun：未删除任何文件）"
} else {
    Write-Log "==== 完成 | 目录释放合计 $totalRounded GB | 命中 $($items.Count) 项 | 耗时 ${elapsedSec}s | 最终可用 $afterGB GB | 日志 $logPath ===="
}
