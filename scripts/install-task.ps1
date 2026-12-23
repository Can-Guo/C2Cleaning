#requires -RunAsAdministrator
<#
  注册/更新/暂停/卸载 C 盘定期清理计划任务
  路径约定：位于 <repo>/scripts/install-task.ps1，调度目标 <repo>/src/core/cleanup-periodic.ps1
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
$scriptsDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptsDir)) { $scriptsDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
if ([string]::IsNullOrWhiteSpace($scriptsDir)) { $scriptsDir = (Get-Location).Path }
$rootDir = Split-Path -Parent $scriptsDir

$configPath = Join-Path $rootDir 'config.json'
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

$runner = Join-Path $rootDir 'src\core\cleanup-periodic.ps1'
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

if ($Uninstall) {
    $t = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($t) { Unregister-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -Confirm:$false; Write-Host "已删除计划任务：$TaskPath$TaskName" }
    else { Write-Host "未找到计划任务：$TaskPath$TaskName" }
    exit 0
}
if (-not (Test-Path -LiteralPath $runner)) { throw "找不到 $runner" }

$action = New-ScheduledTaskAction -Execute $psExe -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $runner + '"') -WorkingDirectory $rootDir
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
$desc = "$schedDesc 清理 C 盘缓存/日志/旧安装包：用户侧缓存 + 系统侧缓存；可用空间低于阈值或距上次 DISM 达周期时执行组件库清理。日志：logs\periodic-cleanup-log.txt"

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
