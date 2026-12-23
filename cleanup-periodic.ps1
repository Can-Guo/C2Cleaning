#requires -Version 5.1
<#
  C 盘定期清理调度脚本（由 Windows 任务计划或启动器调用）
  顺序：1) 用户侧缓存清理（cleanup-C-user.ps1）
        2) 系统侧清理（cleanup-C-elevated-v2.ps1，仅管理员时执行）
           - 默认跳过 DISM；当 C: 可用 < DismThresholdGB，或距上次 DISM >= DismEveryDays 天时执行 DISM
        3) 刷新 HTML 可视化仪表盘数据（build-dashboard.ps1 -> dashboard-data.js）
  用法：
    powershell -NoProfile -ExecutionPolicy Bypass -File cleanup-periodic.ps1
    ... -UserOnly        只清用户侧
    ... -SkipSystem      跳过系统侧
    ... -ForceDism       强制本次执行 DISM
    ... -DismThresholdGB 20 -DismEveryDays 90
    ... -Quiet           不输出到控制台（计划任务用）
#>
[CmdletBinding()]
param(
    [switch]$UserOnly,
    [switch]$SkipSystem,
    [switch]$ForceDism,
    [int]$DismThresholdGB = 20,
    [int]$DismEveryDays = 90,
    [switch]$Quiet
)
$ErrorActionPreference = 'Continue'
$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptDir)) {
    try { $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $scriptDir = $null }
}
if ([string]::IsNullOrWhiteSpace($scriptDir)) { $scriptDir = (Get-Location).Path }

$warnFreeGB = 12
$logMaxKB = 300
$configPath = Join-Path $scriptDir 'config.json'
if (Test-Path -LiteralPath $configPath) {
    try {
        $cfg = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($cfg.thresholds) {
            if (-not $PSBoundParameters.ContainsKey('DismThresholdGB') -and $null -ne $cfg.thresholds.dismThresholdGB) {
                $DismThresholdGB = [int]$cfg.thresholds.dismThresholdGB
            }
            if (-not $PSBoundParameters.ContainsKey('DismEveryDays') -and $null -ne $cfg.thresholds.dismEveryDays) {
                $DismEveryDays = [int]$cfg.thresholds.dismEveryDays
            }
            if ($null -ne $cfg.thresholds.warnFreeGB) { $warnFreeGB = [double]$cfg.thresholds.warnFreeGB }
            if ($null -ne $cfg.thresholds.logMaxKB -and [int]$cfg.thresholds.logMaxKB -ge 50) { $logMaxKB = [int]$cfg.thresholds.logMaxKB }
        }
    } catch {}
}

$logFile = Join-Path $scriptDir 'periodic-cleanup-log.txt'
$dismMarker = Join-Path $scriptDir 'dism-last-date.txt'

if (Test-Path -LiteralPath $logFile) {
    try {
        if ((Get-Item -LiteralPath $logFile).Length -gt ($logMaxKB * 1KB)) {
            Move-Item -LiteralPath $logFile -Destination ($logFile + '.old') -Force -ErrorAction SilentlyContinue
        }
    } catch {}
}

function Get-FreeGB {
    try {
        $di = [System.IO.DriveInfo]::new('C')
        return [math]::Round($di.AvailableFreeSpace / 1GB, 3)
    } catch { return 0 }
}

function Write-Log {
    param([string]$M)
    $l = "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $M
    if (-not $Quiet) { Write-Host $l }
    try { Add-Content -LiteralPath $logFile -Value $l -Encoding UTF8 } catch {}
}

function Invoke-PS1 {
    param([string]$File, [string[]]$Arguments = @())
    if (-not (Test-Path -LiteralPath $File)) { return -1 }
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $File) + $Arguments
    try {
        $out = & powershell.exe @a 2>&1
        if (-not $Quiet) { $out | ForEach-Object { Write-Host $_ } }
        return $LASTEXITCODE
    } catch { return -1 }
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$freeStart = Get-FreeGB
$started = Get-Date
Write-Log "==== 定期清理开始 | 可用 $freeStart GB | 管理员=$isAdmin | 用户=$env:USERNAME ===="

# 1) 用户侧
$userScript = Join-Path $scriptDir 'cleanup-C-user.ps1'
if (Test-Path -LiteralPath $userScript) {
    $f0 = Get-FreeGB
    $rc = Invoke-PS1 -File $userScript
    $f1 = Get-FreeGB
    Write-Log ("[用户侧] 完成(exit={0})，释放 {1:N3} GB -> 可用 {2} GB" -f $rc, ($f1 - $f0), $f1)
} else { Write-Log "[用户侧] 找不到 cleanup-C-user.ps1，跳过" }

# 2) 系统侧
if (-not $UserOnly -and -not $SkipSystem) {
    if ($isAdmin) {
        $sysScript = Join-Path $scriptDir 'cleanup-C-elevated-v2.ps1'
        if (Test-Path -LiteralPath $sysScript) {
            $lastDism = $null
            if (Test-Path -LiteralPath $dismMarker) {
                try { $lastDism = [datetime]::ParseExact((Get-Content -LiteralPath $dismMarker -Raw).Trim(), 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) } catch {}
            }
            $days = if ($lastDism) { [math]::Round(((Get-Date).Date - $lastDism.Date).TotalDays) } else { 9999 }
            $freeNow = Get-FreeGB
            $runDism = $ForceDism -or ($freeNow -lt $DismThresholdGB) -or ($days -ge $DismEveryDays)
            $f0 = Get-FreeGB
            $sysArgs = @()
            if (-not $runDism) { $sysArgs += '-SkipDism' }
            $rc = Invoke-PS1 -File $sysScript -Arguments $sysArgs
            $f1 = Get-FreeGB
            $dismText = if ($runDism) { '执行' } else { '跳过' }
            Write-Log ("[系统侧] 完成(exit={0})，DISM={1}（距上次 {2} 天，清理前可用 {3} GB），释放 {4:N3} GB -> 可用 {5} GB" -f $rc, $dismText, $days, $freeNow, ($f1 - $f0), $f1)
        } else { Write-Log "[系统侧] 找不到 cleanup-C-elevated-v2.ps1，跳过" }
    } else {
        Write-Log "[系统侧] 当前非管理员，跳过（完整清理请用启动器『完整清理』或以管理员运行计划任务）"
    }
} else { Write-Log "[系统侧] 按要求跳过" }

$freeEnd = Get-FreeGB
$dur = [int][math]::Round(((Get-Date) - $started).TotalSeconds, 0)
Write-Log ("==== 结束 | 可用 {0} GB（净增 {1:N3} GB）| 用时 {2}s ====" -f $freeEnd, ($freeEnd - $freeStart), $dur)
if ($freeEnd -lt $warnFreeGB) {
    Write-Log "警告：C 盘可用空间低于 $warnFreeGB GB！请双击『启动C盘清理.cmd』或『打开可视化控制台.cmd』执行完整清理。"
}

# 3) 自动更新 HTML 仪表盘快照
$dashBuilder = Join-Path $scriptDir 'build-dashboard.ps1'
if (Test-Path -LiteralPath $dashBuilder) {
    try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $dashBuilder -Quiet | Out-Null } catch {}
}

if (-not $Quiet) { Write-Host ''; Write-Host "本次清理完成，当前可用 $freeEnd GB。日志：$logFile" -ForegroundColor Green }
exit 0
