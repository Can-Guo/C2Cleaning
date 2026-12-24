#requires -Version 5.1
<#
  C2Cleaning 软隔离区管理脚本（v2.0.0）
  支持：列出隔离批次 / 一键恢复指定批次 / 清空指定或过期批次
  路径约定：位于 <repo>/src/core/quarantine.ps1
#>
[CmdletBinding()]
param(
    [ValidateSet('list','restore','purge','purge-expired')]
    [string]$Action = 'list',
    [string]$BatchId = '',
    [int]$RetentionDays = 7,
    [switch]$Quiet
)

$ErrorActionPreference = 'Continue'
$coreDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($coreDir)) {
    try { $coreDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $coreDir = (Get-Location).Path }
}
$rootDir = Split-Path -Parent (Split-Path -Parent $coreDir)
$historyDir = Join-Path $rootDir 'history'
$indexPath = Join-Path $historyDir 'quarantine-index.json'
if (-not (Test-Path -LiteralPath $historyDir)) { New-Item -ItemType Directory -Path $historyDir -Force | Out-Null }

function Load-Index {
    $list = New-Object System.Collections.Generic.List[object]
    if (Test-Path -LiteralPath $indexPath) {
        try {
            $raw = [System.IO.File]::ReadAllText($indexPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            foreach ($b in $raw) { if ($b -and $b.id) { $list.Add($b) } }
        } catch {}
    }
    return ,$list
}

function Save-Index {
    param($List)
    $arr = New-Object System.Collections.ArrayList
    if ($null -ne $List) { foreach ($x in $List) { if ($null -ne $x) { $null = $arr.Add($x) } } }
    [System.IO.File]::WriteAllText($indexPath, (ConvertTo-Json -InputObject $arr.ToArray() -Depth 6), [System.Text.UTF8Encoding]::new($false))
}

function Move-BackSafe {
    param([string]$Src, [string]$Dst)
    if (-not (Test-Path -LiteralPath $Src)) { return $false }
    try {
        $dstParent = Split-Path -Parent $Dst
        if ($dstParent -and -not (Test-Path -LiteralPath $dstParent)) { New-Item -ItemType Directory -Path $dstParent -Force | Out-Null }
        $srcRoot = [System.IO.Path]::GetPathRoot($Src).ToLowerInvariant()
        $dstRoot = [System.IO.Path]::GetPathRoot($Dst).ToLowerInvariant()
        if ($srcRoot -eq $dstRoot) {
            if ((Get-Item -LiteralPath $Src -Force).PSIsContainer) {
                if (-not (Test-Path -LiteralPath $Dst)) { New-Item -ItemType Directory -Path $Dst -Force | Out-Null }
                Get-ChildItem -LiteralPath $Src -Force -ErrorAction SilentlyContinue | ForEach-Object {
                    Move-Item -LiteralPath $_.FullName -Destination (Join-Path $Dst $_.Name) -Force -ErrorAction SilentlyContinue
                }
                Remove-Item -LiteralPath $Src -Recurse -Force -ErrorAction SilentlyContinue
            } else {
                Move-Item -LiteralPath $Src -Destination $Dst -Force -ErrorAction SilentlyContinue
            }
        } else {
            Copy-Item -LiteralPath $Src -Destination $Dst -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $Src -Recurse -Force -ErrorAction SilentlyContinue
        }
        return $true
    } catch { return $false }
}

$batches = Load-Index

if ($Action -eq 'list') {
    if (-not $Quiet) {
        if ($batches.Count -eq 0) { Write-Host '隔离区为空。' }
        else { $batches | ForEach-Object { Write-Host ("{0} | {1} | {2} 项 | {3} GB | 路径: {4}" -f $_.id, $_.timestamp, $_.itemCount, $_.totalGB, $_.dir) } }
    }
    exit 0
}

if ($Action -eq 'restore') {
    if ([string]::IsNullOrWhiteSpace($BatchId)) { throw '请指定 -BatchId' }
    $target = $batches | Where-Object { $_.id -eq $BatchId } | Select-Object -First 1
    if (-not $target) { throw "未找到隔离批次：$BatchId" }
    $okCnt = 0
    foreach ($it in @($target.items)) {
        if (Move-BackSafe -Src ([string]$it.quarantinedPath) -Dst ([string]$it.originalPath)) { $okCnt++ }
    }
    if ($target.dir -and (Test-Path -LiteralPath ([string]$target.dir))) {
        Remove-Item -LiteralPath ([string]$target.dir) -Recurse -Force -ErrorAction SilentlyContinue
    }
    $remaining = New-Object System.Collections.Generic.List[object]
    foreach ($b in $batches) { if ($b.id -ne $BatchId) { $remaining.Add($b) } }
    Save-Index $remaining
    if (-not $Quiet) { Write-Host "已恢复隔离批次 $BatchId（成功 $okCnt 项）" -ForegroundColor Green }
    exit 0
}

if ($Action -eq 'purge') {
    if ([string]::IsNullOrWhiteSpace($BatchId)) { throw '请指定 -BatchId 或 all' }
    $remaining = New-Object System.Collections.Generic.List[object]
    $removed = 0
    foreach ($b in $batches) {
        if ($BatchId -eq 'all' -or $b.id -eq $BatchId) {
            if ($b.dir -and (Test-Path -LiteralPath ([string]$b.dir))) {
                Remove-Item -LiteralPath ([string]$b.dir) -Recurse -Force -ErrorAction SilentlyContinue
            }
            $removed++
        } else {
            $remaining.Add($b)
        }
    }
    Save-Index $remaining
    if (-not $Quiet) { Write-Host "已彻底清空 $removed 个隔离批次。" -ForegroundColor Green }
    exit 0
}

if ($Action -eq 'purge-expired') {
    $cutoff = (Get-Date).AddDays(-$RetentionDays)
    $remaining = New-Object System.Collections.Generic.List[object]
    $removed = 0
    foreach ($b in $batches) {
        $isExpired = $false
        try {
            $bt = [datetime]::ParseExact([string]$b.timestamp, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
            if ($bt -lt $cutoff) { $isExpired = $true }
        } catch {}
        if ($isExpired) {
            if ($b.dir -and (Test-Path -LiteralPath ([string]$b.dir))) {
                Remove-Item -LiteralPath ([string]$b.dir) -Recurse -Force -ErrorAction SilentlyContinue
            }
            $removed++
        } else {
            $remaining.Add($b)
        }
    }
    Save-Index $remaining
    if (-not $Quiet) { Write-Host "已自动清理 $removed 个超过 $RetentionDays 天的过期隔离批次。" -ForegroundColor Green }
    exit 0
}
