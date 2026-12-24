#requires -Version 5.1
<#
  C2Cleaning 重复大文件雷达（克制版：仅对 ≥ MinMB 的大文件算哈希查重）
  默认保留最新/原位置那份，其余勾选后仅移入非 C 盘软隔离区，绝不直接硬删。
  路径约定：位于 <repo>/src/core/scan-dupes.ps1
#>
[CmdletBinding()]
param(
    [ValidateSet('scan','quarantine','clean')]
    [string]$Action = 'scan',
    [ValidateSet('quarantine','recycle','permanent')]
    [string]$Mode = 'quarantine',
    [int]$MinMB = 20,
    [string]$FilesFile = '',
    [switch]$Quiet
)

$ErrorActionPreference = 'Continue'
$coreDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($coreDir)) {
    try { $coreDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $coreDir = (Get-Location).Path }
}
$rootDir = Split-Path -Parent (Split-Path -Parent $coreDir)
$historyDir = Join-Path $rootDir 'history'
$configPath = Join-Path $rootDir 'config.json'
if (-not (Test-Path -LiteralPath $historyDir)) { New-Item -ItemType Directory -Path $historyDir -Force | Out-Null }
$outPath = Join-Path $historyDir 'last-dupes.json'

function Get-SourceLabel {
    param([string]$FilePath)
    $u = $env:USERPROFILE.TrimEnd('\')
    if ($FilePath.StartsWith("$u\Downloads", [StringComparison]::OrdinalIgnoreCase)) { return 'Downloads' }
    if ($FilePath.StartsWith("$u\Desktop", [StringComparison]::OrdinalIgnoreCase)) { return 'Desktop' }
    if ($FilePath.StartsWith("$u\Documents", [StringComparison]::OrdinalIgnoreCase)) { return 'Documents' }
    if ($FilePath.StartsWith("$u\Pictures", [StringComparison]::OrdinalIgnoreCase)) { return 'Pictures' }
    if ($FilePath.StartsWith("$u\Videos", [StringComparison]::OrdinalIgnoreCase)) { return 'Videos' }
    if ($FilePath.StartsWith("$u\Music", [StringComparison]::OrdinalIgnoreCase)) { return 'Music' }
    return 'User'
}

if ($Action -eq 'quarantine' -or $Action -eq 'clean') {
    if ([string]::IsNullOrWhiteSpace($FilesFile) -or -not (Test-Path -LiteralPath $FilesFile)) {
        throw '请指定有效的 -FilesFile'
    }
    $rawFiles = [System.IO.File]::ReadAllText($FilesFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    $selected = New-Object System.Collections.Generic.List[string]
    foreach ($rf in $rawFiles) { if (-not [string]::IsNullOrWhiteSpace([string]$rf)) { $selected.Add([string]$rf) } }
    if ($Mode -eq 'recycle') { Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction SilentlyContinue }

    $qCustom = ''; $qRetDays = 7
    if (Test-Path -LiteralPath $configPath) {
        try {
            $cfgQ = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            if ($cfgQ.quarantine) {
                if ($cfgQ.quarantine.rootDir) { $qCustom = [string]$cfgQ.quarantine.rootDir }
                if ($cfgQ.quarantine.retentionDays -and [int]$cfgQ.quarantine.retentionDays -ge 1) { $qRetDays = [int]$cfgQ.quarantine.retentionDays }
            }
        } catch {}
    }
    if (-not [string]::IsNullOrWhiteSpace($qCustom) -and $qCustom -match '^([A-Za-z]):\\' -and ($matches[1].ToUpperInvariant() -ne 'C') -and (Test-Path -LiteralPath ($matches[1] + ':\'))) {
        $qRootDir = $qCustom.Trim().Trim('"')
    } else {
        $alt = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' -and $_.Name -notmatch '^C:' } | Sort-Object -Property AvailableFreeSpace -Descending | Select-Object -First 1
        $qRootDir = if ($alt) { Join-Path ($alt.Name.TrimEnd('\')) 'C2Cleaning_Quarantine' } else { Join-Path $historyDir 'quarantine' }
    }
    $batchId = 'dupes-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    $batchDir = Join-Path $qRootDir $batchId
    $userRoot = $env:USERPROFILE.TrimEnd('\').ToLowerInvariant() + '\'
    $movedItems = New-Object System.Collections.Generic.List[object]
    $doneCnt = 0; $skipCnt = 0; $totalGB = 0.0

    foreach ($fp in $selected) {
        if (-not (Test-Path -LiteralPath $fp -PathType Leaf)) { $skipCnt++; continue }
        if (-not $fp.ToLowerInvariant().StartsWith($userRoot)) { $skipCnt++; continue }
        try {
            $fi = Get-Item -LiteralPath $fp -Force -ErrorAction Stop
            if (($fi.Attributes -band [System.IO.FileAttributes]::System) -ne 0) { $skipCnt++; continue }
            if (($fi.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { $skipCnt++; continue }
            $szGB = [math]::Round($fi.Length / 1GB, 4)
            if ($Mode -eq 'quarantine') {
                if (-not (Test-Path -LiteralPath $batchDir)) { New-Item -ItemType Directory -Path $batchDir -Force | Out-Null }
                $safeName = ($fi.Name -replace '[^A-Za-z0-9._\-\u4e00-\u9fa5]', '_') + '_' + ([guid]::NewGuid().ToString('N').Substring(0, 4))
                $dstPath = Join-Path $batchDir $safeName
                Copy-Item -LiteralPath $fp -Destination $dstPath -Force -ErrorAction Stop
                Remove-Item -LiteralPath $fp -Force -ErrorAction Stop
                $movedItems.Add([pscustomobject]@{
                    id = "dupe:$safeName"; label = "重复大文件: $($fi.Name)"
                    originalPath = $fp; quarantinedPath = $dstPath; sizeGB = $szGB
                })
            } elseif ($Mode -eq 'recycle') {
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($fp, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
            } else {
                Remove-Item -LiteralPath $fp -Force -ErrorAction Stop
            }
            $doneCnt++; $totalGB += $szGB
        } catch { $skipCnt++ }
    }
    if ($Mode -eq 'quarantine' -and $movedItems.Count -gt 0) {
        $qIndexPath = Join-Path $historyDir 'quarantine-index.json'
        $arr = New-Object System.Collections.ArrayList
        if (Test-Path -LiteralPath $qIndexPath) {
            try {
                $rawQ = [System.IO.File]::ReadAllText($qIndexPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                foreach ($qb in $rawQ) { if ($qb -and $qb.id) { $null = $arr.Add($qb) } }
            } catch {}
        }
        $null = $arr.Add([pscustomobject]@{
            id = $batchId; timestamp = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            dir = $batchDir; itemCount = $movedItems.Count
            totalGB = [math]::Round($totalGB, 3); retentionDays = $qRetDays
            items = $movedItems.ToArray()
        })
        [System.IO.File]::WriteAllText($qIndexPath, (ConvertTo-Json -InputObject $arr.ToArray() -Depth 6), [System.Text.UTF8Encoding]::new($false))
    }
    if (-not $Quiet) {
        $mLbl = switch ($Mode) { 'recycle' { '移至回收站' } 'permanent' { '永久清除' } default { '移入软隔离' } }
        Write-Host ("重复大文件处理完成（{0}）：{1} 项（{2:N3} GB），跳过 {3} 项。" -f $mLbl, $doneCnt, $totalGB, $skipCnt) -ForegroundColor Green
    }
    exit 0
}

# === 只读查重扫描（仅用户常见大文件目录，跳过 AppData / 系统 / 云占位） ===
$started = Get-Date
$minBytes = [int64]$MinMB * 1MB
$scanRoots = @('Downloads','Desktop','Documents','Pictures','Videos','Music') |
    ForEach-Object { Join-Path $env:USERPROFILE $_ } |
    Where-Object { Test-Path -LiteralPath $_ }

$sizeMap = @{}
$scanned = 0
foreach ($rt in $scanRoots) {
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($rt)
    while ($stack.Count -gt 0) {
        $cur = $stack.Pop()
        try {
            $di = [System.IO.DirectoryInfo]::new($cur)
            foreach ($f in $di.EnumerateFiles()) {
                $scanned++
                if (($f.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                if (($f.Attributes -band [System.IO.FileAttributes]::Offline) -ne 0) { continue }
                if ($f.Length -lt $minBytes) { continue }
                $sz = [int64]$f.Length
                if (-not $sizeMap.ContainsKey($sz)) { $sizeMap[$sz] = New-Object System.Collections.Generic.List[object] }
                $sizeMap[$sz].Add($f)
            }
            foreach ($sub in $di.EnumerateDirectories()) {
                if (($sub.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                if ($sub.Name -in @('node_modules','.git','__pycache__','.venv')) { continue }
                $stack.Push($sub.FullName)
            }
        } catch {}
    }
}

$groups = New-Object System.Collections.Generic.List[object]
$reclaimBytes = 0L
foreach ($kv in $sizeMap.GetEnumerator()) {
    if ($kv.Value.Count -lt 2) { continue }
    $hashMap = @{}
    foreach ($f in $kv.Value) {
        try {
            $h = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256 -ErrorAction Stop).Hash.Substring(0, 16)
            if (-not $hashMap.ContainsKey($h)) { $hashMap[$h] = New-Object System.Collections.Generic.List[object] }
            $hashMap[$h].Add($f)
        } catch {}
    }
    foreach ($hk in $hashMap.Keys) {
        $list = $hashMap[$hk]
        if ($list.Count -lt 2) { continue }
        # 默认保留最新修改 / 最靠近原位置的那份
        $sortedFiles = @($list | Sort-Object -Property LastWriteTime -Descending)
        $fileEntries = New-Object System.Collections.Generic.List[object]
        for ($idx = 0; $idx -lt $sortedFiles.Count; $idx++) {
            $sf = $sortedFiles[$idx]
            $keep = ($idx -eq 0)
            if (-not $keep) { $reclaimBytes += $sf.Length }
            $fileEntries.Add([pscustomobject]@{
                name      = $sf.Name
                path      = $sf.FullName
                source    = (Get-SourceLabel $sf.FullName)
                sizeMB    = [math]::Round($sf.Length / 1MB, 1)
                modified  = $sf.LastWriteTime.ToString('yyyy-MM-dd')
                keepRec   = $keep
            })
        }
        $groups.Add([pscustomobject]@{
            hash          = $hk
            sizeMB        = [math]::Round($kv.Key / 1MB, 1)
            count         = $sortedFiles.Count
            reclaimableMB = [math]::Round(($kv.Key * ($sortedFiles.Count - 1)) / 1MB, 1)
            files         = $fileEntries.ToArray()
        })
    }
}

$sortedGroups = @($groups | Sort-Object -Property reclaimableMB -Descending | Select-Object -First 40)
$elapsedMs = [int]((Get-Date) - $started).TotalMilliseconds
$payload = [ordered]@{
    scannedAt     = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    minMB         = $MinMB
    scannedFiles  = $scanned
    durationMs    = $elapsedMs
    groupCount    = $sortedGroups.Count
    reclaimableMB = [math]::Round($reclaimBytes / 1MB, 1)
    groups        = $sortedGroups
}
[System.IO.File]::WriteAllText($outPath, ($payload | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
if (-not $Quiet) {
    Write-Host ("重复大文件雷达完成：{0} 组重复（可安全隔离释放 {1:N1} MB），耗时 {2}ms" -f $payload.groupCount, $payload.reclaimableMB, $elapsedMs) -ForegroundColor Green
}
