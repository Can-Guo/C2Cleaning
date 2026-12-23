#requires -RunAsAdministrator
<#
  C 盘深度清理脚本 v2（管理员）
  用法（管理员 PowerShell）：
    powershell -NoProfile -ExecutionPolicy Bypass -File cleanup-C-elevated-v2.ps1
  选项：
    -SkipDism           跳过组件库清理（DISM，耗时 10-30 分钟）
    -KeepWinUpdateCache 跳过 Windows 更新缓存清理
  说明：增量、可重复执行；每步记录释放量，单步失败不中断后续步骤。不涉及休眠设置（hiberfil.sys）。
#>
[CmdletBinding()]
param(
    [switch]$SkipDism,
    [switch]$KeepWinUpdateCache
)

$ErrorActionPreference = 'Continue'
$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptDir)) {
    try { $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $scriptDir = $null }
}
if ([string]::IsNullOrWhiteSpace($scriptDir)) { $scriptDir = (Get-Location).Path }

$logMaxKB = 300
$configPath = Join-Path $scriptDir 'config.json'
if (Test-Path -LiteralPath $configPath) {
    try {
        $cfg = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($cfg.thresholds -and $null -ne $cfg.thresholds.logMaxKB -and [int]$cfg.thresholds.logMaxKB -ge 50) {
            $logMaxKB = [int]$cfg.thresholds.logMaxKB
        }
    } catch {}
}

$logPath = Join-Path $scriptDir 'elevated-cleanup-log-v2.txt'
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
    if (-not (Test-Path -LiteralPath $Path)) { return 0 }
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

# ---------- 1. Windows 更新缓存 ----------
if (-not $KeepWinUpdateCache) {
    $before = Get-FreeGB
    $dl = 'C:\Windows\SoftwareDistribution\Download'
    Write-Log "[1] 清理 Windows 更新缓存（$(Get-PathGB $dl) GB）..."
    try {
        # 停服务只为释放文件句柄；bits/dosvc 为按需(Manual)启动，清理后只需确保 wuauserv 恢复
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

# ---------- 2. 升级日志 / 系统临时 / WER ----------
$before = Get-FreeGB
Write-Log "[2] 清理 Panther、Windows\Logs、Windows\Temp、WER..."
$dirs = @(
    'C:\Windows\Panther',
    'C:\Windows\Logs',
    'C:\Windows\Temp',
    'C:\ProgramData\Microsoft\Windows\WER\ReportArchive',
    'C:\ProgramData\Microsoft\Windows\WER\ReportQueue',
    'C:\ProgramData\Microsoft\Windows\WER\Temp',
    'C:\Windows\LiveKernelReports',
    'C:\Windows\Minidump'
)
foreach ($d in $dirs) {
    if (Test-Path -LiteralPath $d) {
        Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
}
Write-Log "[2] 完成，可用 $(Get-FreeGB) GB（本次释放 $([math]::Round((Get-FreeGB) - $before, 3)) GB）"

# ---------- 3. 回收站（彻底清空所有 SID 目录） ----------
$before = Get-FreeGB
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

# ---------- 4. 升级残留 ----------
$before = Get-FreeGB
foreach ($p in @('C:\$WINDOWS.~BT','C:\$WINDOWS.~WS','C:\$WinREAgent','C:\Windows.old')) {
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

# ---------- 5. 传递优化缓存 ----------
$before = Get-FreeGB
try {
    if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) {
        Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue
    }
} catch {}
Write-Log "[5] 传递优化缓存已处理，可用 $(Get-FreeGB) GB（本次释放 $([math]::Round((Get-FreeGB) - $before, 3)) GB）"

# ---------- 6. 组件库清理（WinSxS）----------
if (-not $SkipDism) {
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
        try { Set-Content -LiteralPath (Join-Path $scriptDir 'dism-last-date.txt') -Value (Get-Date -Format 'yyyy-MM-dd') -Encoding ASCII } catch {}
    } catch { Write-Log "[6] DISM 失败：$($_.Exception.Message)" }
} else { Write-Log "[6] 跳过 DISM" }

# ---------- 7. 收尾：Windows\Temp 二次清理 ----------
$before = Get-FreeGB
if (Test-Path -LiteralPath 'C:\Windows\Temp') {
    Get-ChildItem -LiteralPath 'C:\Windows\Temp' -Force -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}
if (Test-Path -LiteralPath 'C:\Windows\SoftwareDistribution\Download') {
    Get-ChildItem -LiteralPath 'C:\Windows\SoftwareDistribution\Download' -Force -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Log "[7] 收尾完成，可用 $(Get-FreeGB) GB（本次释放 $([math]::Round((Get-FreeGB) - $before, 3)) GB）"

Write-Log "================================================================"
Write-Log "系统侧清理结束：最终可用 $(Get-FreeGB) GB"
Write-Log "日志：$logPath"
Write-Host ''
Write-Host "最终可用空间：$(Get-FreeGB) GB" -ForegroundColor Green
