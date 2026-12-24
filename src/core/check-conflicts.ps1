#requires -Version 5.1
<#
  C2Cleaning 清理前冲突检测（只读，毫秒级）
  检测：Windows 更新进行中 / 待重启、备份与同步进程、物理磁盘健康异常
  路径约定：位于 <repo>/src/core/check-conflicts.ps1
#>
[CmdletBinding()]
param(
    [switch]$ReturnJson,
    [switch]$Quiet
)

$ErrorActionPreference = 'Continue'
$coreDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($coreDir)) {
    try { $coreDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $coreDir = (Get-Location).Path }
}
$rootDir = Split-Path -Parent (Split-Path -Parent $coreDir)
$historyDir = Join-Path $rootDir 'history'
if (-not (Test-Path -LiteralPath $historyDir)) { New-Item -ItemType Directory -Path $historyDir -Force | Out-Null }
$outPath = Join-Path $historyDir 'last-conflicts.json'

$warnings = New-Object System.Collections.Generic.List[object]

# 1. Windows 更新活动与待重启检测
try {
    $wuProcs = @(Get-Process -Name @('TiWorker','TrustedInstaller','MoUsoCoreWorker','UsoClient') -ErrorAction SilentlyContinue)
    if ($wuProcs.Count -gt 0) {
        $names = (@($wuProcs | Select-Object -ExpandProperty ProcessName -Unique)) -join ', '
        $warnings.Add([pscustomobject]@{
            id = 'win-update-active'
            severity = 'high'
            title = 'Windows 更新正在后台运行'
            titleEn = 'Windows Update is active'
            detail = "检测到系统更新组件运行中（$names），此时执行 L2/L3 清理可能导致更新失败或损坏，建议等待更新完成后再清理。"
            detailEn = "Active update processes detected ($names). Postpone L2/L3 cleanup until Windows Update finishes."
            blockAdvice = 'postpone-l2l3'
        })
    }
} catch {}

try {
    $rebootKeys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    )
    $needReboot = $false
    foreach ($rk in $rebootKeys) {
        if (Test-Path -LiteralPath $rk -ErrorAction SilentlyContinue) { $needReboot = $true; break }
    }
    if ($needReboot) {
        $warnings.Add([pscustomobject]@{
            id = 'win-reboot-pending'
            severity = 'high'
            title = '系统存在待重启的更新'
            titleEn = 'Windows reboot pending for updates'
            detail = '系统更新等待重启完成，建议先重启电脑后再执行 L2/L3 或 DISM 清理。'
            detailEn = 'Updates are waiting for a restart. Reboot before running L2/L3 or DISM cleanup.'
            blockAdvice = 'postpone-l2l3'
        })
    }
} catch {}

# 2. 备份软件进程检测
try {
    $backupProcs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessName -match '^(wbengine|sdclt|acronis|veeam|macrium|backblaze|duplicati|urbackup|restic|rclone)'
    })
    if ($backupProcs.Count -gt 0) {
        $names = (@($backupProcs | Select-Object -ExpandProperty ProcessName -Unique)) -join ', '
        $warnings.Add([pscustomobject]@{
            id = 'backup-active'
            severity = 'medium'
            title = '检测到备份任务正在运行'
            titleEn = 'Backup task is currently running'
            detail = "运行中的备份进程：$names。建议等备份结束后再清理，避免快照不一致。"
            detailEn = "Running backup process(es): $names. Wait until backup completes."
            blockAdvice = 'postpone-l2l3'
        })
    }
} catch {}

# 3. 物理磁盘健康状态检测（只读）
try {
    $badDisks = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object {
        ($_.HealthStatus -and $_.HealthStatus -ne 'Healthy') -or ($_.OperationalStatus -and $_.OperationalStatus -notin @('OK','Healthy'))
    })
    if ($badDisks.Count -gt 0) {
        $desc = ($badDisks | ForEach-Object { "$($_.FriendlyName)($($_.HealthStatus))" }) -join ', '
        $warnings.Add([pscustomobject]@{
            id = 'disk-health'
            severity = 'high'
            title = '磁盘健康状态异常'
            titleEn = 'Disk health warning detected'
            detail = "检测到物理磁盘状态异常：$desc。请立即备份重要数据，推迟大规模清理。"
            detailEn = "Abnormal disk status: $desc. Back up important data immediately and postpone cleanup."
            blockAdvice = 'postpone-l2l3'
        })
    }
} catch {}

$payload = [ordered]@{
    checkedAt     = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    hasConflict   = ($warnings.Count -gt 0)
    conflictCount = $warnings.Count
    warnings      = $warnings.ToArray()
}
$json = $payload | ConvertTo-Json -Depth 5
[System.IO.File]::WriteAllText($outPath, $json, [System.Text.UTF8Encoding]::new($false))
if (-not $Quiet) {
    if ($warnings.Count -eq 0) { Write-Host '[OK] 清理前冲突检测通过，当前无更新/备份/磁盘异常冲突。' -ForegroundColor Green }
    else { Write-Host ("[WARN] 检测到 {0} 项潜在冲突，建议推迟 L2/L3 清理。" -f $warnings.Count) -ForegroundColor Yellow }
}
if ($ReturnJson) { return $json }
