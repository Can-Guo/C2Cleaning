#requires -RunAsAdministrator
<#
  C 盘系统侧提权清理脚本（管理员）
  路径约定：位于 <repo>/src/core/cleanup-system.ps1
    - 配置：<repo>/config.json
    - 日志：<repo>/logs/cleanup-system-log.txt
    - 标记：<repo>/history/dism-last-date.txt
  说明：增量、可重复执行；每步记录释放量，单步失败不中断后续步骤。不涉及休眠设置（hiberfil.sys）。
#>
[CmdletBinding()]
param(
    [switch]$SkipDism,
    [switch]$KeepWinUpdateCache,
    [string]$ExcludeIdsFile = ''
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

$logMaxKB = 300
$configPath = Join-Path $rootDir 'config.json'
if (Test-Path -LiteralPath $configPath) {
    try {
        $cfg = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($cfg.thresholds -and $null -ne $cfg.thresholds.logMaxKB -and [int]$cfg.thresholds.logMaxKB -ge 50) {
            $logMaxKB = [int]$cfg.thresholds.logMaxKB
        }
    } catch {}
}

$logPath = Join-Path $logsDir 'cleanup-system-log.txt'
if (Test-Path -LiteralPath $logPath) {
    try {
        if ((Get-Item -LiteralPath $logPath).Length -gt ($logMaxKB * 1KB)) {
            Move-Item -LiteralPath $logPath -Destination ($logPath + '.old') -Force -ErrorAction SilentlyContinue
        }
    } catch {}
}

function Write-Log {
    param([string]$Message)
    $line = "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Write-Host $line
    try { Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8 } catch {}
}

function Get-FreeGB {
    try {
        $di = [System.IO.DriveInfo]::new('C')
        return [math]::Round($di.AvailableFreeSpace / 1GB, 3)
    } catch { return 0 }
}

function Get-PathGB {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -ErrorAction SilentlyContinue)) { return 0 }
    try {
        $s = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue |
              Measure-Object -Property Length -Sum).Sum
        if ($null -eq $s) { return 0 }
        return [math]::Round($s / 1GB, 3)
    } catch { return 0 }
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Write-Log "================================================================"
Write-Log "系统侧 C 盘清理开始 | 管理员=$isAdmin | 起始可用=$(Get-FreeGB) GB"
if (-not $isAdmin) {
    Write-Log "错误：未以管理员身份运行，退出。"
    exit 1
}

$excludeIds = @{}
if (-not [string]::IsNullOrWhiteSpace($ExcludeIdsFile) -and (Test-Path -LiteralPath $ExcludeIdsFile)) {
    try {
        $idList = [System.IO.File]::ReadAllText($ExcludeIdsFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($id in @($idList)) {
            if (-not [string]::IsNullOrWhiteSpace($id)) { $excludeIds[([string]$id).ToLowerInvariant()] = $true }
        }
    } catch {}
}
function Test-IdSkipped {
    param([string]$Id)
    return $excludeIds.ContainsKey($Id.ToLowerInvariant())
}

# 1. Windows 更新缓存
if ((-not $KeepWinUpdateCache) -and (-not (Test-IdSkipped 'wu'))) {
    $before = Get-FreeGB
    $dl = 'C:\Windows\SoftwareDistribution\Download'
    Write-Log "[1] 清理 Windows 更新缓存（$(Get-PathGB $dl) GB）..."
    try {
        foreach ($svc in @('wuauserv','bits')) {
            try { Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue } catch {}
        }
        if (Test-Path -LiteralPath $dl) {
            Get-ChildItem -LiteralPath $dl -Force -ErrorAction SilentlyContinue |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        }
        try { Start-Service -Name 'wuauserv' -ErrorAction SilentlyContinue } catch {}
        $w = Get-Service -Name 'wuauserv' -ErrorAction SilentlyContinue
        if ($w -and $w.Status -ne 'Running') { Write-Log "    提示：wuauserv 当前为 $($w.Status)，重启或触发更新时会自动启动" }
        Write-Log "[1] 完成，可用 $(Get-FreeGB) GB（本次释放 $([math]::Round((Get-FreeGB) - $before, 3)) GB）"
    } catch { Write-Log "[1] 失败：$($_.Exception.Message)" }
} else { Write-Log "[1] 跳过 Windows 更新缓存" }

# 2. 升级日志 / 系统临时 / WER / 转储
$before = Get-FreeGB
Write-Log "[2] 清理 Panther、Windows\Logs、Windows\Temp、WER..."
$dirs = @(
    @{ id = 'panther';     path = 'C:\Windows\Panther' },
    @{ id = 'logs';        path = 'C:\Windows\Logs' },
    @{ id = 'wintemp';     path = 'C:\Windows\Temp' },
    @{ id = 'wer_archive'; path = 'C:\ProgramData\Microsoft\Windows\WER\ReportArchive' },
    @{ id = 'wer_queue';   path = 'C:\ProgramData\Microsoft\Windows\WER\ReportQueue' },
    @{ id = 'wer_temp';    path = 'C:\ProgramData\Microsoft\Windows\WER\Temp' },
    @{ id = 'livekernel';  path = 'C:\Windows\LiveKernelReports' },
    @{ id = 'minidump';    path = 'C:\Windows\Minidump' }
)
foreach ($d in $dirs) {
    if (Test-IdSkipped $d.id) { Write-Log "[2] 跳过 $($d.path)（本次已取消勾选）"; continue }
    if (Test-Path -LiteralPath $d.path) {
        Get-ChildItem -LiteralPath $d.path -Force -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
}
Write-Log "[2] 完成，可用 $(Get-FreeGB) GB（本次释放 $([math]::Round((Get-FreeGB) - $before, 3)) GB）"

# 3. 回收站（所有 SID 目录）
$before = Get-FreeGB
if (Test-IdSkipped 'recycle') {
    Write-Log "[3] 跳过回收站（本次已取消勾选）"
} else {
Write-Log "[3] 清空回收站..."
try { Clear-RecycleBin -Force -DriveLetter C -ErrorAction SilentlyContinue } catch {}
try {
    Get-ChildItem -LiteralPath 'C:\$Recycle.Bin' -Force -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.PSIsContainer) {
            Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
} catch { Write-Log "    回收站删除异常：$($_.Exception.Message)" }
Write-Log "[3] 完成，回收站剩余 $(Get-PathGB 'C:\$Recycle.Bin') GB；可用 $(Get-FreeGB) GB（本次释放 $([math]::Round((Get-FreeGB) - $before, 3)) GB）"
}

# 4. 升级残留
$before = Get-FreeGB
foreach ($entry in @(
    @{ id = 'bt';          path = 'C:\$WINDOWS.~BT' },
    @{ id = 'ws';          path = 'C:\$WINDOWS.~WS' },
    @{ id = 'winre';       path = 'C:\$WinREAgent' },
    @{ id = 'windows_old'; path = 'C:\Windows.old' }
)) {
    $p = $entry.path
    if (Test-IdSkipped $entry.id) { Write-Log "[4] 跳过 $p（本次已取消勾选）"; continue }
    if (Test-Path -LiteralPath $p) {
        Write-Log "[4] 删除升级残留 $p（$(Get-PathGB $p) GB）..."
        try {
            takeown.exe /f "$p" /r /d y 2>&1 | Out-Null
            icacls.exe "$p" /grant "Administrators:F" /t /c 2>&1 | Out-Null
            Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue
        } catch { Write-Log "    删除失败：$($_.Exception.Message)" }
    }
}
Write-Log "[4] 完成，可用 $(Get-FreeGB) GB（本次释放 $([math]::Round((Get-FreeGB) - $before, 3)) GB）"

# 5. 传递优化缓存
$before = Get-FreeGB
if (Test-IdSkipped 'do') {
    Write-Log "[5] 跳过传递优化缓存（本次已取消勾选）"
} else {
try {
    if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) {
        Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue
    }
} catch {}
Write-Log "[5] 传递优化缓存已处理，可用 $(Get-FreeGB) GB（本次释放 $([math]::Round((Get-FreeGB) - $before, 3)) GB）"
}

# 6. 组件库清理（WinSxS）
if ((-not $SkipDism) -and (-not (Test-IdSkipped 'dism'))) {
    $before = Get-FreeGB
    Write-Log "[6] DISM 分析组件库（AnalyzeComponentStore）..."
    try {
        & dism.exe /Online /Cleanup-Image /AnalyzeComponentStore 2>&1 | ForEach-Object {
            $s = [string]$_
            Write-Host $s
            if (-not [string]::IsNullOrWhiteSpace($s) -and $s -notmatch '^\s*\[[=\s\d\.%]+\]\s*$') {
                try { Add-Content -LiteralPath $logPath -Value ("    " + $s) -Encoding UTF8 } catch {}
            }
        }
    } catch { Write-Log "    分析失败：$($_.Exception.Message)" }
    Write-Log "[6] DISM 组件库清理 StartComponentCleanup /ResetBase 开始（可能 10-30 分钟，请勿关闭窗口）..."
    try {
        & dism.exe /Online /Cleanup-Image /StartComponentCleanup /ResetBase 2>&1 | ForEach-Object {
            $s = [string]$_
            Write-Host $s
            if (-not [string]::IsNullOrWhiteSpace($s) -and $s -notmatch '^\s*\[[=\s\d\.%]+\]\s*$') {
                try { Add-Content -LiteralPath $logPath -Value ("    " + $s) -Encoding UTF8 } catch {}
            }
        }
        Write-Log "[6] DISM 完成，可用 $(Get-FreeGB) GB（本次释放 $([math]::Round((Get-FreeGB) - $before, 3)) GB）"
        try { Set-Content -LiteralPath (Join-Path $historyDir 'dism-last-date.txt') -Value (Get-Date -Format 'yyyy-MM-dd') -Encoding ASCII } catch {}
    } catch { Write-Log "[6] DISM 失败：$($_.Exception.Message)" }
} else { Write-Log "[6] 跳过 DISM" }

# 7. 收尾
$before = Get-FreeGB
if ((-not (Test-IdSkipped 'wintemp')) -and (Test-Path -LiteralPath 'C:\Windows\Temp')) {
    Get-ChildItem -LiteralPath 'C:\Windows\Temp' -Force -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}
if ((-not $KeepWinUpdateCache) -and (-not (Test-IdSkipped 'wu')) -and (Test-Path -LiteralPath 'C:\Windows\SoftwareDistribution\Download')) {
    Get-ChildItem -LiteralPath 'C:\Windows\SoftwareDistribution\Download' -Force -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Log "[7] 收尾完成，可用 $(Get-FreeGB) GB（本次释放 $([math]::Round((Get-FreeGB) - $before, 3)) GB）"

Write-Log "================================================================"
Write-Log "系统侧清理结束：最终可用 $(Get-FreeGB) GB"
Write-Log "日志：$logPath"
Write-Host ''
Write-Host "最终可用空间：$(Get-FreeGB) GB" -ForegroundColor Green
