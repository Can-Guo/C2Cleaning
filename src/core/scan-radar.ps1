#requires -Version 5.1
<#
  C2Cleaning 只读大文件雷达（v1.4.0）
  - 严格只读：绝不删除、修改或移动任何文件
  - 自动跳过 Junction/符号链接（ReparsePoint）防死循环
  - 单独识别 OneDrive 云端按需占位文件（Offline / RecallOnDataAccess），避免误判真实物理占用
  输出：<repo>/history/last-radar.json
#>
[CmdletBinding()]
param(
    [string]$ScanRoot = $env:USERPROFILE,
    [int]$TopFiles = 25,
    [int]$TopDirs = 15,
    [int]$MinFileMB = 50,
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

$sw = [System.Diagnostics.Stopwatch]::StartNew()
$minBytes = [int64]$MinFileMB * 1MB
$attrReparse = [System.IO.FileAttributes]::ReparsePoint
$attrOffline = [System.IO.FileAttributes]::Offline
$attrRecallData = 0x00400000
$attrRecallOpen = 0x00040000

$scannedFiles = 0
$skippedReparse = 0
$cloudOnlyFiles = 0
$cloudOnlyBytes = [int64]0
$largeFiles = New-Object System.Collections.Generic.List[object]
$dirTotals = @{}

$stack = New-Object System.Collections.Generic.Stack[string]
if (Test-Path -LiteralPath $ScanRoot -ErrorAction SilentlyContinue) {
    $stack.Push($ScanRoot)
}

$normRoot = $ScanRoot.TrimEnd('\')

while ($stack.Count -gt 0) {
    $cur = $stack.Pop()
    try {
        $di = [System.IO.DirectoryInfo]::new($cur)
        # Skip reparse point dirs
        if (($di.Attributes -band $attrReparse) -ne 0) {
            $skippedReparse++
            continue
        }

        $subDirs = $null
        try { $subDirs = $di.EnumerateDirectories() } catch { continue }
        foreach ($sd in $subDirs) {
            try {
                if (($sd.Attributes -band $attrReparse) -ne 0) {
                    $skippedReparse++
                    continue
                }
                $stack.Push($sd.FullName)
            } catch {}
        }

        $files = $null
        try { $files = $di.EnumerateFiles() } catch { continue }
        $dirPhysBytes = [int64]0
        foreach ($f in $files) {
            try {
                $scannedFiles++
                $attrs = [int]$f.Attributes
                $isCloud = (($attrs -band [int]$attrOffline) -ne 0) -or
                           (($attrs -band $attrRecallData) -ne 0) -or
                           (($attrs -band $attrRecallOpen) -ne 0)
                $len = [int64]$f.Length
                if ($isCloud) {
                    $cloudOnlyFiles++
                    $cloudOnlyBytes += $len
                } else {
                    $dirPhysBytes += $len
                }

                if ($len -ge $minBytes) {
                    $largeFiles.Add([pscustomobject]@{
                        name      = [string]$f.Name
                        path      = [string]$f.FullName
                        dir       = [string]$f.DirectoryName
                        sizeGB    = [math]::Round($len / 1GB, 3)
                        sizeMB    = [math]::Round($len / 1MB, 1)
                        cloudOnly = [bool]$isCloud
                        modified  = $f.LastWriteTime.ToString('yyyy-MM-dd')
                    })
                }
            } catch {}
        }

        # Aggregate direct physical size into bucket up to depth 3 below ScanRoot
        if ($dirPhysBytes -gt 0) {
            $bucket = $cur
            if ($cur.StartsWith($normRoot, [System.StringComparison]::OrdinalIgnoreCase) -and $cur.Length -gt $normRoot.Length) {
                $rel = $cur.Substring($normRoot.Length).TrimStart('\')
                $parts = $rel -split '\\'
                if ($parts.Count -ge 2) {
                    $bucket = Join-Path $normRoot (Join-Path $parts[0] $parts[1])
                } else {
                    $bucket = Join-Path $normRoot $parts[0]
                }
            }
            if ($dirTotals.ContainsKey($bucket)) { $dirTotals[$bucket] += $dirPhysBytes }
            else { $dirTotals[$bucket] = $dirPhysBytes }
        }
    } catch {}
}

$sw.Stop()
$topFileArr = @($largeFiles | Sort-Object -Property sizeGB -Descending | Select-Object -First $TopFiles)
$topDirArr = @(
    $dirTotals.GetEnumerator() |
    Sort-Object -Property Value -Descending |
    Select-Object -First $TopDirs |
    ForEach-Object {
        [pscustomobject]@{
            path   = [string]$_.Key
            sizeGB = [math]::Round([double]$_.Value / 1GB, 3)
        }
    }
)

$result = [ordered]@{
    timestamp      = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    scanRoot       = [string]$ScanRoot
    elapsedSec     = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    scannedFiles   = [int]$scannedFiles
    skippedReparse = [int]$skippedReparse
    cloudOnlyFiles = [int]$cloudOnlyFiles
    cloudOnlyGB    = [math]::Round([double]$cloudOnlyBytes / 1GB, 2)
    minFileMB      = [int]$MinFileMB
    topFiles       = $topFileArr
    topDirs        = $topDirArr
}

$outPath = Join-Path $historyDir 'last-radar.json'
[System.IO.File]::WriteAllText($outPath, ($result | ConvertTo-Json -Depth 5), [System.Text.UTF8Encoding]::new($false))

if (-not $Quiet) {
    Write-Host ("大文件雷达完成：{0} 文件，耗时 {1}s，跳过联接 {2}，云占位 {3} 文件 ({4} GB)，命中大文件 {5} 个" -f `
        $scannedFiles, $result.elapsedSec, $skippedReparse, $cloudOnlyFiles, $result.cloudOnlyGB, $topFileArr.Count) -ForegroundColor Green
}
