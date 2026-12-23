#requires -Version 5.1
<#
  C 盘清理启动器（由 启动C盘清理.cmd 调用；也可直接右键用 PowerShell 运行）
  提供：立即完整清理 / 仅用户侧清理 / 查看日志 / 注册或卸载定期清理计划任务 / HTML 可视化控制台
#>
$ErrorActionPreference = 'Continue'
$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptDir)) {
    try { $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $scriptDir = (Get-Location).Path }
}
$TaskPath = '\C-Cleanup\'
$TaskName = 'C盘定期清理'
$logFile = Join-Path $scriptDir 'periodic-cleanup-log.txt'
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

function FreeGB {
    try { return [math]::Round([System.IO.DriveInfo]::new('C').AvailableFreeSpace / 1GB, 2) } catch { return 0 }
}
function TotalGB {
    try { return [math]::Round([System.IO.DriveInfo]::new('C').TotalSize / 1GB, 0) } catch { return 100 }
}

function Show-Header {
    Clear-Host
    Write-Host '==============================================================' -ForegroundColor Cyan
    Write-Host '                C 盘清理启动器（定期 + 可视化）' -ForegroundColor Cyan
    Write-Host '==============================================================' -ForegroundColor Cyan
    Write-Host ("  当前 C: 可用空间 : {0} GB / {1} GB" -f (FreeGB), (TotalGB)) -ForegroundColor Green
    $t = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($t) {
        $info = Get-ScheduledTaskInfo -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
        $next = if ($info -and $info.NextRunTime) { $info.NextRunTime.ToString('yyyy-MM-dd HH:mm') } else { '—' }
        Write-Host ("  定期清理任务     : 已注册 | 下次 {0} | 上次结果 {1}" -f $next, $(if ($info) { $info.LastTaskResult } else { '—' })) -ForegroundColor Green
    } else {
        Write-Host '  定期清理任务     : 未注册（选 4 注册）' -ForegroundColor Yellow
    }
    Write-Host ''
}

:main while ($true) {
    Show-Header
    Write-Host '  1) 立即完整清理（用户侧 + 系统侧；会弹 UAC 授权，约 1-5 分钟）'
    Write-Host '  2) 仅用户侧清理（无需管理员，约 2-10 秒）'
    Write-Host '  3) 查看最近清理日志'
    Write-Host '  4) 注册 / 修复定期清理计划任务（需 UAC 授权，一次即可）'
    Write-Host '  5) 卸载定期清理计划任务'
    Write-Host '  6) 启动 HTML 可视化控制台（支持在线预览扫描/清理/配置）'
    Write-Host '  7) 刷新并打开静态仪表盘（dashboard.html）'
    Write-Host '  0) 退出'
    Write-Host ''
    $c = Read-Host '请选择'
    switch ($c.Trim()) {
        '1' {
            Write-Host '正在请求管理员权限（请在弹出的 UAC 窗口点『是』）...' -ForegroundColor Yellow
            try {
                $p = Start-Process -FilePath $psExe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $scriptDir 'cleanup-periodic.ps1')`"")
                Write-Host "完整清理结束 (exit=$($p.ExitCode))。当前可用 $(FreeGB) GB" -ForegroundColor Green
            } catch { Write-Host "未获得管理员权限或已取消：$($_.Exception.Message)" -ForegroundColor Red }
            Write-Host ''; Read-Host '按回车返回菜单' | Out-Null
        }
        '2' {
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptDir 'cleanup-periodic.ps1') -UserOnly
            Write-Host ''; Read-Host '按回车返回菜单' | Out-Null
        }
        '3' {
            Write-Host '--- periodic-cleanup-log.txt（最近 30 行）---' -ForegroundColor Cyan
            if (Test-Path -LiteralPath $logFile) { Get-Content -LiteralPath $logFile -Encoding UTF8 -Tail 30 } else { Write-Host '（尚无日志）' }
            Write-Host ''; Read-Host '按回车返回菜单' | Out-Null
        }
        '4' {
            Write-Host '正在请求管理员权限（请在弹出的 UAC 窗口点『是』）...' -ForegroundColor Yellow
            try {
                $p = Start-Process -FilePath $psExe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $scriptDir 'install-cleanup-tasks.ps1')`"")
                Write-Host "注册结束 (exit=$($p.ExitCode))" -ForegroundColor Green
            } catch { Write-Host "未获得管理员权限或已取消：$($_.Exception.Message)" -ForegroundColor Red }
            Write-Host ''; Read-Host '按回车返回菜单' | Out-Null
        }
        '5' {
            Write-Host '正在请求管理员权限（请在弹出的 UAC 窗口点『是』）...' -ForegroundColor Yellow
            try {
                $p = Start-Process -FilePath $psExe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $scriptDir 'install-cleanup-tasks.ps1')`"", '-Uninstall')
                Write-Host "卸载结束 (exit=$($p.ExitCode))" -ForegroundColor Green
            } catch { Write-Host "未获得管理员权限或已取消：$($_.Exception.Message)" -ForegroundColor Red }
            Write-Host ''; Read-Host '按回车返回菜单' | Out-Null
        }
        '6' {
            $uiScript = Join-Path $scriptDir 'start-ui.ps1'
            if (Test-Path -LiteralPath $uiScript) {
                Start-Process -FilePath $psExe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$uiScript`"") | Out-Null
                Write-Host '已启动 HTML 可视化控制台，浏览器将自动打开。' -ForegroundColor Green
            } else { Write-Host '未找到 start-ui.ps1' -ForegroundColor Red }
            Start-Sleep -Milliseconds 1200
        }
        '7' {
            $builder = Join-Path $scriptDir 'build-dashboard.ps1'
            if (Test-Path -LiteralPath $builder) {
                & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $builder | Out-Null
            }
            $dash = Join-Path $scriptDir 'dashboard.html'
            if (Test-Path -LiteralPath $dash) { Start-Process $dash | Out-Null; Write-Host '已打开静态仪表盘。' -ForegroundColor Green }
            else { Write-Host '未找到 dashboard.html' -ForegroundColor Red }
            Start-Sleep -Milliseconds 900
        }
        '0' { break main }
        default { Write-Host '无效选择' -ForegroundColor Yellow; Start-Sleep -Milliseconds 700 }
    }
}
