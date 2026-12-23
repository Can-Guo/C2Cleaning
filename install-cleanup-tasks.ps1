#requires -RunAsAdministrator
<#
  注册/更新/暂停/卸载 C 盘定期清理计划任务（Windows 任务计划程序，关闭控制台也照常运行）
  优先读取 CLI 参数；未显式传入时自动读取同目录 config.json 的 task 配置。
  用法（管理员 PowerShell）：
    powershell -NoProfile -ExecutionPolicy Bypass -File install-cleanup-tasks.ps1
    powershell ... -File install-cleanup-tasks.ps1 -Frequency Daily -At '21:30'
    powershell ... -File install-cleanup-tasks.ps1 -Frequency Weekly -DayOfWeek Sunday -At '20:00'
    powershell ... -File install-cleanup-tasks.ps1 -Disabled
    powershell ... -File install-cleanup-tasks.ps1 -Uninstall
#>
[CmdletBinding()]
param(
    [string]$TaskPath = '\C-Cleanup\',
    [string]$TaskName = 'C盘定期清理',
    [ValidateSet('Weekly','Daily')]
    [string]$Frequency = 'Weekly',
    [ValidateSet('Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday')]
    [string]$DayOfWeek = 'Sunday',
    [string]$At = '20:00',
    [switch]$Disabled,
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'
$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptDir)) { $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
if ([string]::IsNullOrWhiteSpace($scriptDir)) { $scriptDir = (Get-Location).Path }

$configPath = Join-Path $scriptDir 'config.json'
if (Test-Path -LiteralPath $configPath) {
    try {
        $cfg = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($cfg -and $cfg.task) {
            if (-not $PSBoundParameters.ContainsKey('TaskPath') -and $cfg.task.path) { $TaskPath = [string]$cfg.task.path }
            if (-not $PSBoundParameters.ContainsKey('TaskName') -and $cfg.task.name) { $TaskName = [string]$cfg.task.name }
            if (-not $PSBoundParameters.ContainsKey('Frequency') -and $cfg.task.frequency -in @('Weekly','Daily')) { $Frequency = [string]$cfg.task.frequency }
            if (-not $PSBoundParameters.ContainsKey('DayOfWeek') -and $cfg.task.dayOfWeek) { $DayOfWeek = [string]$cfg.task.dayOfWeek }
            if (-not $PSBoundParameters.ContainsKey('At') -and $cfg.task.time) { $At = [string]$cfg.task.time }
            if (-not $PSBoundParameters.ContainsKey('Disabled') -and ($null -ne $cfg.task.enabled) -and (-not [bool]$cfg.task.enabled)) {
                $Disabled = $true
            }
        }
    } catch {}
}

if ($At -notmatch '^\d{1,2}:\d{2}$') { throw "时间格式无效：$At（应为 HH:mm，如 20:00）" }

$runner = Join-Path $scriptDir 'cleanup-periodic.ps1'
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

if ($Uninstall) {
    $t = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($t) { Unregister-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -Confirm:$false; Write-Host "已删除计划任务：$TaskPath$TaskName" }
    else { Write-Host "未找到计划任务：$TaskPath$TaskName" }
    exit 0
}
if (-not (Test-Path -LiteralPath $runner)) { throw "找不到 $runner" }

$action = New-ScheduledTaskAction -Execute $psExe -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $runner + '"') -WorkingDirectory $scriptDir
if ($Frequency -eq 'Daily') {
    $trigger = New-ScheduledTaskTrigger -Daily -At $At
    $schedDesc = "每天 $At"
} else {
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $DayOfWeek -At $At
    $schedDesc = "每周 $DayOfWeek $At"
}
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 120) -RestartCount 0
if ($Disabled) { $settings.Enabled = $false }

$user = "$env:USERDOMAIN\$env:USERNAME"
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
$desc = "$schedDesc 清理 C 盘缓存/日志/旧安装包：用户侧缓存 + 系统侧缓存；可用空间低于阈值或距上次 DISM 达周期时执行组件库清理。日志：periodic-cleanup-log.txt"

if (Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Unregister-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -Confirm:$false
}
Register-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Description $desc | Out-Null
$info = Get-ScheduledTaskInfo -TaskPath $TaskPath -TaskName $TaskName
$stateText = if ($Disabled) { '已注册但暂停（Disabled）' } else { '已启用（Ready）' }
Write-Host "已注册计划任务：$TaskPath$TaskName [$stateText]" -ForegroundColor Green
Write-Host "执行账户：$user（仅登录时运行，最高权限，运行时不弹 UAC）"
Write-Host "触发时间：$schedDesc（错过则在下次可用时补跑）"
Write-Host "脚本：$runner"
Write-Host "下次运行：$($info.NextRunTime)"
