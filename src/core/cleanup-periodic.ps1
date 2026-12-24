#requires -Version 5.1
<#
  C 盘定期清理调度脚本（位于 <repo>/src/core/cleanup-periodic.ps1）
  顺序：1) 用户侧缓存清理（src/core/cleanup-user.ps1）
        2) 系统侧清理（src/core/cleanup-system.ps1，仅管理员时执行）
        3) 刷新 HTML 仪表盘快照（src/core/build-dashboard.ps1 -> src/ui/dashboard-data.js）
#>
[CmdletBinding()]
param(
    [switch]$UserOnly,
    [switch]$SkipSystem,
    [switch]$ForceDism,
    [int]$DismThresholdGB = 20,
    [int]$DismEveryDays = 90,
    [string]$ExcludeUserFile = '',
    [string]$ExcludeSystemFile = '',
    [switch]$SkipRecycleBin,
    [switch]$Quarantine,
    [switch]$SkipRestorePoint,
    [switch]$TestToast,
    [switch]$Quiet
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

$warnFreeGB = 12
$logMaxKB = 300
$rpEnabled = $true
$rpRetentionDays = 7
$configPath = Join-Path $rootDir 'config.json'
if (Test-Path -LiteralPath $configPath) {
    try {
        $cfg = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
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
        if ($cfg.restorePoint) {
            if ($null -ne $cfg.restorePoint.enabled) { $rpEnabled = [bool]$cfg.restorePoint.enabled }
            if ($null -ne $cfg.restorePoint.retentionDays -and [int]$cfg.restorePoint.retentionDays -ge 1) { $rpRetentionDays = [int]$cfg.restorePoint.retentionDays }
        }
    } catch {}
}

$logFile = Join-Path $logsDir 'periodic-cleanup-log.txt'
$dismMarker = Join-Path $historyDir 'dism-last-date.txt'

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

function Send-LowSpaceToast {
    param([string]$Title, [string]$Body)
    try {
        [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
        [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
        $escTitle = [System.Security.SecurityElement]::Escape($Title)
        $escBody = [System.Security.SecurityElement]::Escape($Body)
        $xmlText = "<toast><visual><binding template='ToastGeneric'><text>$escTitle</text><text>$escBody</text></binding></visual></toast>"
        $doc = New-Object Windows.Data.Xml.Dom.XmlDocument
        $doc.LoadXml($xmlText)
        $toast = New-Object Windows.UI.Notifications.ToastNotification $doc
        $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show($toast)
        return $true
    } catch {
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
            Add-Type -AssemblyName System.Drawing -ErrorAction Stop
            $ni = New-Object System.Windows.Forms.NotifyIcon
            $ni.Icon = [System.Drawing.SystemIcons]::Warning
            $ni.Visible = $true
            $ni.ShowBalloonTip(6000, $Title, $Body, [System.Windows.Forms.ToolTipIcon]::Warning)
            Start-Sleep -Seconds 2
            $ni.Dispose()
            return $true
        } catch { return $false }
    }
}

if ($TestToast) {
    $ok = Send-LowSpaceToast -Title 'C2Cleaning 测试提醒' -Body ("当前 C 盘可用 {0} GB（低于阈值时将自动弹出此类通知）" -f (Get-FreeGB))
    Write-Host "Toast sent=$ok"
    exit 0
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$freeStart = Get-FreeGB
$started = Get-Date
Write-Log "==== 定期清理开始 | 可用 $freeStart GB | 管理员=$isAdmin | 用户=$env:USERNAME ===="

# 1) 用户侧
$userScript = Join-Path $coreDir 'cleanup-user.ps1'
if (Test-Path -LiteralPath $userScript) {
    $f0 = Get-FreeGB
    $userArgs = @()
    if (-not [string]::IsNullOrWhiteSpace($ExcludeUserFile)) { $userArgs += @('-ExcludeFile', $ExcludeUserFile) }
    if ($SkipRecycleBin) { $userArgs += '-SkipRecycleBin' }
    if ($Quarantine) { $userArgs += '-Quarantine' }
    $rc = Invoke-PS1 -File $userScript -Arguments $userArgs
    $f1 = Get-FreeGB
    Write-Log ("[用户侧] 完成(exit={0})，释放 {1:N3} GB -> 可用 {2} GB" -f $rc, ($f1 - $f0), $f1)
} else { Write-Log "[用户侧] 找不到 src/core/cleanup-user.ps1，跳过" }

# 2) 系统侧
if (-not $UserOnly -and -not $SkipSystem) {
    if ($isAdmin) {
        $sysScript = Join-Path $coreDir 'cleanup-system.ps1'
        if (Test-Path -LiteralPath $sysScript) {
            $lastDism = $null
            if (Test-Path -LiteralPath $dismMarker) {
                try { $lastDism = [datetime]::ParseExact((Get-Content -LiteralPath $dismMarker -Raw).Trim(), 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) } catch {}
            }
            $days = if ($lastDism) { [math]::Round(((Get-Date).Date - $lastDism.Date).TotalDays) } else { 9999 }
            $freeNow = Get-FreeGB
            $runDism = $ForceDism -or ($freeNow -lt $DismThresholdGB) -or ($days -ge $DismEveryDays)

            # 后悔药策略（写死）：
            #   L3（含 DISM /ResetBase）：必须创建还原点，失败硬终止（exit 43），绝不允许跳过！
            #   L2（跳过 DISM）：默认创建还原点，失败暂停（exit 42）允许用户确认后跳过。
            #   L1（用户侧）：不需要还原点（软隔离兜底）。
            $rpScript = Join-Path $coreDir 'restore-point.ps1'
            if (Test-Path -LiteralPath $rpScript) {
                $null = Invoke-PS1 -File $rpScript -Arguments @('-Action','prune','-RetentionDays',"$rpRetentionDays")
                if ($runDism) {
                    $rpRc = Invoke-PS1 -File $rpScript -Arguments @('-Action','create','-RetentionDays',"$rpRetentionDays",'-Reason','L3完整清理(DISM)前强制保护')
                    if ($rpRc -ne 0) {
                        Write-Log "[后悔药][L3硬拦截] DISM /ResetBase 清理必须先成功创建系统还原点(exit=$rpRc)，已强制中止（不允许跳过）。"
                        $dashBuilder = Join-Path $coreDir 'build-dashboard.ps1'
                        if (Test-Path -LiteralPath $dashBuilder) { try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $dashBuilder -Quiet | Out-Null } catch {} }
                        exit 43
                    }
                    Write-Log "[后悔药][L3] 已成功创建强制系统还原点（保留 $rpRetentionDays 天）。"
                } elseif ($rpEnabled -and -not $SkipRestorePoint) {
                    $rpRc = Invoke-PS1 -File $rpScript -Arguments @('-Action','create','-RetentionDays',"$rpRetentionDays",'-Reason','L2系统侧清理前保护')
                    if ($rpRc -ne 0) {
                        Write-Log "[后悔药][L2] 系统还原点创建失败(exit=$rpRc)，已暂停等待用户决定是否跳过继续。"
                        $dashBuilder = Join-Path $coreDir 'build-dashboard.ps1'
                        if (Test-Path -LiteralPath $dashBuilder) { try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $dashBuilder -Quiet | Out-Null } catch {} }
                        exit 42
                    }
                    Write-Log "[后悔药][L2] 已成功创建系统还原点（保留 $rpRetentionDays 天）。"
                } elseif ($SkipRestorePoint) {
                    Write-Log "[后悔药][L2] 用户已明确选择跳过还原点，继续执行 L2 系统侧清理（跳过 DISM）。"
                }
            }
            $f0 = Get-FreeGB
            $sysArgs = @()
            if (-not $runDism) { $sysArgs += '-SkipDism' }
            if (-not [string]::IsNullOrWhiteSpace($ExcludeSystemFile)) { $sysArgs += @('-ExcludeIdsFile', $ExcludeSystemFile) }
            $rc = Invoke-PS1 -File $sysScript -Arguments $sysArgs
            $f1 = Get-FreeGB
            $dismText = if ($runDism) { '执行' } else { '跳过' }
            Write-Log ("[系统侧] 完成(exit={0})，DISM={1}（距上次 {2} 天，清理前可用 {3} GB），释放 {4:N3} GB -> 可用 {5} GB" -f $rc, $dismText, $days, $freeNow, ($f1 - $f0), $f1)
        } else { Write-Log "[系统侧] 找不到 src/core/cleanup-system.ps1，跳过" }
    } else {
        Write-Log "[系统侧] 当前非管理员，跳过（完整清理请通过控制台或启动器授权运行）"
    }
} else { Write-Log "[系统侧] 按要求跳过" }

$freeEnd = Get-FreeGB
$dur = [int][math]::Round(((Get-Date) - $started).TotalSeconds, 0)
$actualNetGB = [math]::Round(($freeEnd - $freeStart), 3)
Write-Log ("==== 结束 | 可用 {0} GB（净增 {1:N3} GB）| 用时 {2}s ====" -f $freeEnd, $actualNetGB, $dur)

# 2.5) 写入「空间账本」诚实清理回执 history/space-ledger.json（保留最近 20 笔）
try {
    $estGB = 0.0; $lockedCnt = 0
    $drFile = Join-Path $historyDir 'last-dryrun.json'
    if (Test-Path -LiteralPath $drFile) {
        $drObj = [System.IO.File]::ReadAllText($drFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($drObj -and $null -ne $drObj.totalGB) { $estGB = [math]::Round([double]$drObj.totalGB, 3) }
        if ($drObj -and $drObj.activeLocks) { $lockedCnt = @($drObj.activeLocks).Count }
    }
    $gapGB = [math]::Round($estGB - $actualNetGB, 3)
    $gapReasons = New-Object System.Collections.Generic.List[string]
    if ($lockedCnt -gt 0) { $gapReasons.Add("检测到 $lockedCnt 个运行中进程，部分被占用文件已跳过") }
    if ($Quarantine) { $gapReasons.Add("已开启软隔离（若落在 C 盘则仍占用空间，7 天后或清空才释放）") }
    if (-not $UserOnly -and -not $SkipSystem -and $isAdmin) { $gapReasons.Add("系统还原点或后台系统日志可能临时占用部分空间") }
    if ($gapReasons.Count -eq 0 -and $gapGB -gt 0.05) { $gapReasons.Add("部分临时文件在清理期间被软件重新写入或受权限保护") }
    if ($gapReasons.Count -eq 0) { $gapReasons.Add("账目一致（实际释放与预估基本相符）") }

    $ledgerPath = Join-Path $historyDir 'space-ledger.json'
    $ledgerArr = New-Object System.Collections.ArrayList
    if (Test-Path -LiteralPath $ledgerPath) {
        $rawLed = [System.IO.File]::ReadAllText($ledgerPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($le in $rawLed) { if ($le -and $le.id) { $null = $ledgerArr.Add($le) } }
    }
    $null = $ledgerArr.Add([pscustomobject]@{
        id           = 'led-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
        timestamp    = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        scope        = $(if ($UserOnly) { 'L1' } else { 'L2/L3' })
        quarantine   = [bool]$Quarantine
        freeBeforeGB = $freeStart
        freeAfterGB  = $freeEnd
        estimatedGB  = $estGB
        actualGB     = $actualNetGB
        gapGB        = $gapGB
        reasons      = $gapReasons.ToArray()
        durationS    = $dur
    })
    $keepLed = if ($ledgerArr.Count -gt 20) { @($ledgerArr.ToArray() | Select-Object -Last 20) } else { $ledgerArr.ToArray() }
    [System.IO.File]::WriteAllText($ledgerPath, (ConvertTo-Json -InputObject @($keepLed) -Depth 5), [System.Text.UTF8Encoding]::new($false))
} catch {}
if ($freeEnd -lt $warnFreeGB) {
    Write-Log "警告：C 盘可用空间低于 $warnFreeGB GB！请打开可视化控制台执行完整清理。"
    $null = Send-LowSpaceToast -Title 'C 盘空间告警（C2Cleaning）' -Body "清理后 C 盘仅剩 $freeEnd GB（低于 $warnFreeGB GB），请打开控制台使用「大文件雷达」排查。"
}

# 3) 自动更新仪表盘快照
$dashBuilder = Join-Path $coreDir 'build-dashboard.ps1'
if (Test-Path -LiteralPath $dashBuilder) {
    try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $dashBuilder -Quiet | Out-Null } catch {}
}

if (-not $Quiet) { Write-Host ''; Write-Host "本次清理完成，当前可用 $freeEnd GB。日志：$logFile" -ForegroundColor Green }
exit 0
