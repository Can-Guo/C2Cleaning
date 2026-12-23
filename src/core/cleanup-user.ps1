#requires -Version 5.1
<#
  C 盘用户侧定期清理脚本（无需管理员）
  路径约定：位于 <repo>/src/core/cleanup-user.ps1
    - 配置：<repo>/config.json
    - 日志：<repo>/logs/cleanup-user-log.txt
    - 快照：<repo>/history/last-dryrun.json | last-user-run.json
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [string]$ExcludeFile = '',
    [switch]$SkipRecycleBin
)

$ErrorActionPreference = 'Continue'
$coreDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($coreDir)) {
    try { $coreDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $coreDir = (Get-Location).Path }
}
$rootDir = Split-Path -Parent (Split-Path -Parent $coreDir)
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

function Test-PathExcluded {
    param([string]$Path)
    if ($excludeExact.Count -eq 0) { return $false }
    return $excludeExact.ContainsKey($Path.ToLowerInvariant())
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

function Get-FreeGB {
    try {
        $di = [System.IO.DriveInfo]::new('C')
        return [math]::Round($di.AvailableFreeSpace / 1GB, 3)
    } catch { return 0 }
}

function SzGB {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -ErrorAction SilentlyContinue)) { return 0 }
    try {
        $s = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue |
              Measure-Object -Property Length -Sum).Sum
        if ($null -eq $s) { return 0 }
        return [math]::Round($s / 1GB, 3)
    } catch { return 0 }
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

$U = $env:USERPROFILE
$L = Join-Path $U 'AppData\Local'
$R = Join-Path $U 'AppData\Roaming'

# 分类白名单目录目标
$dirTargets = @(
    @{ Category = 'temp';     Label = '用户临时文件 Temp';                  Path = "$L\Temp" },
    @{ Category = 'temp';     Label = '崩溃转储 CrashDumps';                Path = "$L\CrashDumps" },
    @{ Category = 'pkg';      Label = 'uv 缓存';                            Path = "$L\uv\cache" },
    @{ Category = 'pkg';      Label = 'npm 缓存';                           Path = "$L\npm-cache" },
    @{ Category = 'pkg';      Label = 'pnpm store';                         Path = "$L\pnpm\store" },
    @{ Category = 'pkg';      Label = 'pnpm 缓存';                          Path = "$L\pnpm-cache" },
    @{ Category = 'pkg';      Label = 'pip 缓存';                           Path = "$L\pip\cache" },
    @{ Category = 'edge';     Label = 'Edge Cache';                         Path = "$L\Microsoft\Edge\User Data\Default\Cache" },
    @{ Category = 'edge';     Label = 'Edge Code Cache';                    Path = "$L\Microsoft\Edge\User Data\Default\Code Cache" },
    @{ Category = 'edge';     Label = 'Edge GPUCache';                      Path = "$L\Microsoft\Edge\User Data\Default\GPUCache" },
    @{ Category = 'edge';     Label = 'Edge Service Worker';                Path = "$L\Microsoft\Edge\User Data\Default\Service Worker" },
    @{ Category = 'edge';     Label = 'Edge component_crx_cache';           Path = "$L\Microsoft\Edge\User Data\component_crx_cache" },
    @{ Category = 'edge';     Label = 'Edge GrShaderCache';                 Path = "$L\Microsoft\Edge\User Data\GrShaderCache" },
    @{ Category = 'edge';     Label = 'Edge ShaderCache';                   Path = "$L\Microsoft\Edge\User Data\ShaderCache" },
    @{ Category = 'chrome';   Label = 'Chrome Cache';                       Path = "$L\Google\Chrome\User Data\Default\Cache" },
    @{ Category = 'chrome';   Label = 'Chrome Code Cache';                  Path = "$L\Google\Chrome\User Data\Default\Code Cache" },
    @{ Category = 'chrome';   Label = 'Chrome GPUCache';                    Path = "$L\Google\Chrome\User Data\Default\GPUCache" },
    @{ Category = 'chrome';   Label = 'Chrome Service Worker';              Path = "$L\Google\Chrome\User Data\Default\Service Worker" },
    @{ Category = 'chrome';   Label = 'Chrome component_crx_cache';         Path = "$L\Google\Chrome\User Data\component_crx_cache" },
    @{ Category = 'chrome';   Label = 'Chrome extensions_crx_cache';        Path = "$L\Google\Chrome\User Data\extensions_crx_cache" },
    @{ Category = 'chrome';   Label = 'Chrome optimization_guide_model';    Path = "$L\Google\Chrome\User Data\optimization_guide_model_store" },
    @{ Category = 'chrome';   Label = 'Chrome CertificateRevocation';       Path = "$L\Google\Chrome\User Data\CertificateRevocation" },
    @{ Category = 'chrome';   Label = 'Chrome Safe Browsing';               Path = "$L\Google\Chrome\User Data\Safe Browsing" },
    @{ Category = 'chrome';   Label = 'Chrome WasmTtsEngine';               Path = "$L\Google\Chrome\User Data\WasmTtsEngine" },
    @{ Category = 'jianying'; Label = '剪映日志 Log';                       Path = "$L\JianyingPro\User Data\Log" },
    @{ Category = 'jianying'; Label = '剪映缓存 Cache';                     Path = "$L\JianyingPro\User Data\Cache" },
    @{ Category = 'jianying'; Label = '剪映内嵌浏览器 CEF';                 Path = "$L\JianyingPro\User Data\CEF" },
    @{ Category = 'doubao';   Label = '豆包 gecko_cache';                   Path = "$L\Doubao\User Data\gecko_cache" },
    @{ Category = 'doubao';   Label = '豆包 sandbox_runtime';               Path = "$L\Doubao\User Data\sandbox_runtime" },
    @{ Category = 'doubao';   Label = '豆包 hot_fix';                       Path = "$L\Doubao\User Data\hot_fix" },
    @{ Category = 'doubao';   Label = '豆包 sandbox_envs_dir';              Path = "$L\Doubao\User Data\Default\sandbox_envs_dir" },
    @{ Category = 'other';    Label = 'WinGet 下载包';                      Path = "$L\Microsoft\WinGet\Packages" },
    @{ Category = 'other';    Label = 'OneDrive 日志';                      Path = "$L\Microsoft\OneDrive\logs" },
    @{ Category = 'lark';     Label = '飞书更新包 update';                  Path = "$R\LarkShell\update" },
    @{ Category = 'lark';     Label = '飞书 sandbox_runtime';               Path = "$R\LarkShell\sandbox_runtime" },
    @{ Category = 'lark';     Label = '飞书 sdk_storage 日志';              Path = "$R\LarkShell\sdk_storage\log" },
    @{ Category = 'wechat';   Label = '微信 xwechat 日志';                  Path = "$R\Tencent\xwechat\log" },
    @{ Category = 'wechat';   Label = '企业微信补丁 patch';                 Path = "$R\Tencent\WXWork\patch" },
    @{ Category = 'dreamina'; Label = '即梦更新包';                         Path = "$R\dreamina-desktop\updates\packages" },
    @{ Category = 'dreamina'; Label = '即梦缓存';                           Path = "$R\dreamina-desktop\Cache" },
    @{ Category = 'editors';  Label = 'Cursor CachedData';                  Path = "$R\Cursor\CachedData" },
    @{ Category = 'editors';  Label = 'Cursor logs';                        Path = "$R\Cursor\logs" },
    @{ Category = 'editors';  Label = 'VS Code Cache';                      Path = "$R\Code\Cache" },
    @{ Category = 'editors';  Label = 'VS Code CachedData';                 Path = "$R\Code\CachedData" },
    @{ Category = 'editors';  Label = 'VS Code Code Cache';                 Path = "$R\Code\Code Cache" },
    @{ Category = 'editors';  Label = 'VS Code GPUCache';                   Path = "$R\Code\GPUCache" },
    @{ Category = 'editors';  Label = 'VS Code logs';                       Path = "$R\Code\logs" },
    @{ Category = 'editors';  Label = 'VS Code CachedExtensionVSIXs';       Path = "$R\Code\CachedExtensionVSIXs" }
)

$ahaUsers = Join-Path $R 'LarkShell\aha\users'
if (Test-Path -LiteralPath $ahaUsers -ErrorAction SilentlyContinue) {
    foreach ($u in (Get-ChildItem -LiteralPath $ahaUsers -Directory -Force -ErrorAction SilentlyContinue)) {
        foreach ($sub in @(
            @{ Rel = 'profile_explorer\Service Worker'; Label = "飞书 SW ($($u.Name))" },
            @{ Rel = 'profile_explorer\Cache';          Label = "飞书 Cache ($($u.Name))" },
            @{ Rel = 'profile_explorer\Code Cache';     Label = "飞书 Code Cache ($($u.Name))" },
            @{ Rel = 'doubao\sandbox_envs_dir';         Label = "飞书内嵌豆包沙箱 ($($u.Name))" }
        )) {
            $dirTargets += @{ Category = 'lark'; Label = $sub.Label; Path = (Join-Path $u.FullName $sub.Rel) }
        }
    }
}

$started = Get-Date
$freeStart = Get-FreeGB
Write-Log "==== 用户侧清理开始 | DryRun=$DryRun | 可用 $freeStart GB | 用户 $env:USERNAME ===="

$total = 0.0
$seen = @{}
$items = New-Object System.Collections.Generic.List[object]

function Invoke-ContentClean {
    param([string]$Path, [string]$Category, [string]$Label)
    if (-not (Test-CategoryEnabled $Category)) { return 0 }
    if (Test-PathProtected $Path) { return 0 }
    if (Test-PathExcluded $Path) {
        Write-Log "[跳过] 本次已取消勾选：$Path"
        return 0
    }
    if (-not (Test-Path -LiteralPath $Path -ErrorAction SilentlyContinue)) { return 0 }
    if ($seen.ContainsKey($Path)) { return 0 }
    $seen[$Path] = $true

    $sz = SzGB $Path
    if ($sz -lt $minCleanSizeGB) { return 0 }

    if ($DryRun) {
        Write-Log ("[DRY] {0,8:N3} GB  {1}" -f $sz, $Path)
        $items.Add([pscustomobject]@{
            category = $Category; label = $Label; path = $Path
            kind = '目录内容'; beforeGB = $sz; freedGB = 0; afterGB = $sz
        })
        return $sz
    }

    Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    $after = SzGB $Path
    $freed = [math]::Round($sz - $after, 3)
    if ($freed -lt 0) { $freed = 0 }
    Write-Log ("[{0,6:N3} GB] {1}  (剩余 {2:N3} GB)" -f $freed, $Path, $after)
    $items.Add([pscustomobject]@{
        category = $Category; label = $Label; path = $Path
        kind = '目录内容'; beforeGB = $sz; freedGB = $freed; afterGB = $after
    })
    return $freed
}

foreach ($t in $dirTargets) {
    $r = Invoke-ContentClean -Path $t.Path -Category $t.Category -Label $t.Label
    if ($r) { $total += $r }
}

if (Test-CategoryEnabled 'jianying') {
    $jyDl = Join-Path $L 'JianyingPro\User Data\Download'
    if ((Test-Path -LiteralPath $jyDl -ErrorAction SilentlyContinue) -and (-not (Test-PathProtected $jyDl))) {
        $oldExe = Get-ChildItem -LiteralPath $jyDl -Force -File -Filter 'update_*.exe' -ErrorAction SilentlyContinue
        foreach ($f in $oldExe) {
            if (Test-PathProtected $f.FullName) { continue }
            if (Test-PathExcluded $f.FullName) { Write-Log "[跳过] 本次已取消勾选：$($f.FullName)"; continue }
            $sz = [math]::Round($f.Length / 1GB, 3)
            if ($DryRun) {
                Write-Log ("[DRY] {0,8:N3} GB  {1}" -f $sz, $f.FullName)
                $total += $sz
                $items.Add([pscustomobject]@{
                    category = 'jianying'; label = "剪映旧安装包 $($f.Name)"; path = $f.FullName
                    kind = '文件'; beforeGB = $sz; freedGB = 0; afterGB = $sz
                })
                continue
            }
            try {
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                $total += $sz
                Write-Log ("[{0,6:N3} GB] {1}" -f $sz, $f.FullName)
                $items.Add([pscustomobject]@{
                    category = 'jianying'; label = "剪映旧安装包 $($f.Name)"; path = $f.FullName
                    kind = '文件'; beforeGB = $sz; freedGB = $sz; afterGB = 0
                })
            } catch {}
        }
    }
}

if (Test-CategoryEnabled 'updaters') {
    foreach ($u in (Get-ChildItem -LiteralPath $L -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'updater' })) {
        $r = Invoke-ContentClean -Path $u.FullName -Category 'updaters' -Label "更新器 $($u.Name)"
        if ($r) { $total += $r }
    }
}

if (Test-CategoryEnabled 'packages') {
    $pkgRoot = Join-Path $L 'Packages'
    if (Test-Path -LiteralPath $pkgRoot -ErrorAction SilentlyContinue) {
        foreach ($pkg in (Get-ChildItem -LiteralPath $pkgRoot -Directory -Force -ErrorAction SilentlyContinue)) {
            foreach ($sub in @('LocalCache', 'TempState')) {
                $r = Invoke-ContentClean -Path (Join-Path $pkg.FullName $sub) -Category 'packages' -Label "UWP $($pkg.Name)\$sub"
                if ($r) { $total += $r }
            }
        }
    }
}

if ((-not $DryRun) -and (-not $SkipRecycleBin) -and (Test-CategoryEnabled 'recycle')) {
    try { Clear-RecycleBin -Force -DriveLetter C -ErrorAction SilentlyContinue } catch {}
}

$afterGB = Get-FreeGB
$elapsedSec = [math]::Round(((Get-Date) - $started).TotalSeconds, 1)
$totalRounded = [math]::Round($total, 3)

$summaryObj = [ordered]@{
    timestamp  = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    dryRun     = [bool]$DryRun
    freeBefore = $freeStart
    freeAfter  = $afterGB
    totalGB    = $totalRounded
    elapsedSec = $elapsedSec
    itemCount  = $items.Count
    items      = @($items | Sort-Object -Property beforeGB -Descending)
}
$jsonFile = Join-Path $historyDir ($(if ($DryRun) { 'last-dryrun.json' } else { 'last-user-run.json' }))
try {
    [System.IO.File]::WriteAllText($jsonFile, ($summaryObj | ConvertTo-Json -Depth 5), [System.Text.UTF8Encoding]::new($false))
} catch {}

if ($DryRun) {
    Write-Log "==== 预览完成 | 预计可释放合计 $totalRounded GB | 命中 $($items.Count) 项 | 耗时 ${elapsedSec}s | 当前可用 $afterGB GB ===="
    Write-Log "（DryRun：未删除任何文件）"
} else {
    Write-Log "==== 完成 | 目录释放合计 $totalRounded GB | 命中 $($items.Count) 项 | 耗时 ${elapsedSec}s | 最终可用 $afterGB GB | 日志 $logPath ===="
}
