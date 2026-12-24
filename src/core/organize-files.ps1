#requires -Version 5.1
<#
  C2Cleaning 「归位」文件整理助手（只读扫描 + 非 C 盘可撤销归档，绝不删除）
  路径约定：位于 <repo>/src/core/organize-files.ps1
#>
[CmdletBinding()]
param(
    [ValidateSet('scan','archive','undo','clean')]
    [string]$Action = 'scan',
    [ValidateSet('desktop','user-libs','non-c')]
    [string]$DestMode = 'desktop',
    [ValidateSet('quarantine','recycle','permanent')]
    [string]$Mode = 'quarantine',
    [string]$TargetRoot = '',
    [string]$FilesFile = '',
    [string]$BatchId = '',
    [int]$LargeMB = 100,
    [int]$StaleDays = 90,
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
$scanOutPath = Join-Path $historyDir 'last-organizer.json'
$batchesPath = Join-Path $historyDir 'organizer-batches.json'

function Resolve-NonCRoot {
    param([string]$Requested)
    if ([string]::IsNullOrWhiteSpace($Requested) -and (Test-Path -LiteralPath $configPath)) {
        try {
            $cfg = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            if ($cfg.organizer -and $cfg.organizer.targetDir) { $Requested = [string]$cfg.organizer.targetDir }
        } catch {}
    }
    if (-not [string]::IsNullOrWhiteSpace($Requested)) {
        $rt = $Requested.Trim().Trim('"')
        if ($rt -match '^([A-Za-z]):\\' -and ($matches[1].ToUpperInvariant() -ne 'C')) {
            $drv = $matches[1].ToUpperInvariant() + ':\'
            try {
                $di = [System.IO.DriveInfo]::new($drv)
                if ($di.IsReady -and $di.DriveType -eq 'Fixed') { return $rt }
            } catch {}
        }
        throw '归档目标目录必须位于非 C 盘的就绪固定磁盘'
    }
    $alt = [System.IO.DriveInfo]::GetDrives() |
        Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' -and $_.Name -notmatch '^C:' } |
        Sort-Object -Property AvailableFreeSpace -Descending |
        Select-Object -First 1
    if (-not $alt) { throw '未检测到可用的非 C 盘，无法安全归档' }
    return (Join-Path ($alt.Name.TrimEnd('\')) 'C2Cleaning_Archive')
}

function Load-Batches {
    $list = New-Object System.Collections.Generic.List[object]
    if (Test-Path -LiteralPath $batchesPath) {
        try {
            $raw = [System.IO.File]::ReadAllText($batchesPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            foreach ($b in $raw) { if ($b -and $b.id) { $list.Add($b) } }
        } catch {}
    }
    return ,$list
}

function Save-Batches {
    param($List)
    $arr = New-Object System.Collections.ArrayList
    if ($null -ne $List) { foreach ($x in $List) { if ($null -ne $x) { $null = $arr.Add($x) } } }
    [System.IO.File]::WriteAllText($batchesPath, (ConvertTo-Json -InputObject $arr.ToArray() -Depth 6), [System.Text.UTF8Encoding]::new($false))
}

function Get-FileGroup {
    param([string]$Ext)
    $e = $Ext.ToLowerInvariant()
    if ($e -in @('.exe','.msi','.msix','.appx','.dmg','.iso','.img')) { return 'installers' }
    if ($e -in @('.zip','.rar','.7z','.tar','.gz','.bz2','.xz','.cab')) { return 'archives' }
    if ($e -in @('.png','.jpg','.jpeg','.webp','.gif','.bmp','.svg','.heic','.ico','.raw','.tif','.tiff')) { return 'images' }
    if ($e -in @('.pdf','.doc','.docx','.xls','.xlsx','.ppt','.pptx','.txt','.md','.csv','.epub','.rtf','.odt')) { return 'documents' }
    if ($e -in @('.mp4','.mkv','.mov','.avi','.wmv','.flv','.webm')) { return 'video' }
    if ($e -in @('.mp3','.wav','.flac','.m4a','.aac','.ogg')) { return 'music' }
    if ($e -in @('.py','.js','.ts','.tsx','.jsx','.mjs','.cjs','.java','.c','.cpp','.h','.cs','.go','.rs','.sql','.ipynb','.html','.css','.vue','.svelte','.json','.yaml','.yml','.ps1','.sh','.bat','.cmd','.sln','.csproj','.xml','.toml')) { return 'projects' }
    return 'others'
}

if ($Action -eq 'undo') {
    if ([string]::IsNullOrWhiteSpace($BatchId)) { throw '请指定 -BatchId' }
    $batches = Load-Batches
    $target = $batches | Where-Object { $_.id -eq $BatchId } | Select-Object -First 1
    if (-not $target) { throw "未找到归档批次：$BatchId" }
    $okCnt = 0
    $touchedDirs = @{}
    foreach ($it in @($target.items)) {
        $src = [string]$it.archivedPath
        $dst = [string]$it.originalPath
        if (-not (Test-Path -LiteralPath $src)) { continue }
        try {
            $srcParent = Split-Path -Parent $src
            $dstParent = Split-Path -Parent $dst
            if ($dstParent -and -not (Test-Path -LiteralPath $dstParent)) { New-Item -ItemType Directory -Path $dstParent -Force | Out-Null }
            $finalDst = $dst
            if (Test-Path -LiteralPath $finalDst) {
                $base = [System.IO.Path]::GetFileNameWithoutExtension($dst)
                $ext = [System.IO.Path]::GetExtension($dst)
                $i = 1
                while (Test-Path -LiteralPath $finalDst) { $finalDst = Join-Path $dstParent "$base (restored $i)$ext"; $i++ }
            }
            $srcRoot = [System.IO.Path]::GetPathRoot($src).ToLowerInvariant()
            $dstRoot = [System.IO.Path]::GetPathRoot($finalDst).ToLowerInvariant()
            if ($srcRoot -eq $dstRoot) {
                Move-Item -LiteralPath $src -Destination $finalDst -Force -ErrorAction Stop
            } else {
                Copy-Item -LiteralPath $src -Destination $finalDst -Force -ErrorAction Stop
                Remove-Item -LiteralPath $src -Force -ErrorAction Stop
            }
            if ($srcParent) { $touchedDirs[$srcParent] = $true }
            $okCnt++
        } catch {}
    }
    # 若桌面分类目录在撤销后完全为空，顺手移除空目录
    if ($target.destMode -eq 'desktop') {
        foreach ($td in $touchedDirs.Keys) {
            try {
                if ((Test-Path -LiteralPath $td) -and ((Get-ChildItem -LiteralPath $td -Force -ErrorAction SilentlyContinue | Measure-Object).Count -eq 0)) {
                    Remove-Item -LiteralPath $td -Force -ErrorAction SilentlyContinue
                }
            } catch {}
        }
    }
    $remaining = New-Object System.Collections.Generic.List[object]
    foreach ($b in $batches) { if ($b.id -ne $BatchId) { $remaining.Add($b) } }
    Save-Batches $remaining
    if (-not $Quiet) { Write-Host "已撤销归档批次 $BatchId（恢复 $okCnt 个文件）" -ForegroundColor Green }
    exit 0
}

if ($Action -eq 'clean') {
    if ([string]::IsNullOrWhiteSpace($FilesFile) -or -not (Test-Path -LiteralPath $FilesFile)) {
        throw '请指定有效的 -FilesFile'
    }
    $rawSel = [System.IO.File]::ReadAllText($FilesFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    $selected = New-Object System.Collections.Generic.List[string]
    foreach ($rs in $rawSel) { if (-not [string]::IsNullOrWhiteSpace([string]$rs)) { $selected.Add([string]$rs) } }
    $allowedRoots = @(
        (Join-Path $env:USERPROFILE 'Downloads').ToLowerInvariant(),
        (Join-Path $env:USERPROFILE 'Desktop').ToLowerInvariant()
    )
    if ($Mode -eq 'recycle') { Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction SilentlyContinue }
    $qRootDir = ''; $qRetDays = 7
    if ($Mode -eq 'quarantine') {
        $qCustom = ''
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
    }
    $batchId = 'orgclean-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    $batchDir = if ($qRootDir) { Join-Path $qRootDir $batchId } else { '' }
    $movedItems = New-Object System.Collections.Generic.List[object]
    $doneCnt = 0; $skipped = 0; $totalGB = 0.0

    foreach ($fpRaw in $selected) {
        $fp = ([string]$fpRaw).Trim()
        if ([string]::IsNullOrWhiteSpace($fp) -or -not (Test-Path -LiteralPath $fp -PathType Leaf)) { $skipped++; continue }
        $low = $fp.ToLowerInvariant()
        $inAllowed = $false
        foreach ($ar in $allowedRoots) { if ($low.StartsWith($ar + '\')) { $inAllowed = $true; break } }
        if (-not $inAllowed) { $skipped++; continue }
        try {
            $fi = Get-Item -LiteralPath $fp -Force -ErrorAction Stop
            if (($fi.Attributes -band [System.IO.FileAttributes]::System) -ne 0) { $skipped++; continue }
            if (($fi.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { $skipped++; continue }
            $szGB = [math]::Round($fi.Length / 1GB, 4)
            if ($Mode -eq 'quarantine') {
                if (-not (Test-Path -LiteralPath $batchDir)) { New-Item -ItemType Directory -Path $batchDir -Force | Out-Null }
                $safeName = ($fi.Name -replace '[^A-Za-z0-9._\-\u4e00-\u9fa5]', '_') + '_' + ([guid]::NewGuid().ToString('N').Substring(0, 4))
                $dstPath = Join-Path $batchDir $safeName
                Copy-Item -LiteralPath $fp -Destination $dstPath -Force -ErrorAction Stop
                Remove-Item -LiteralPath $fp -Force -ErrorAction Stop
                $movedItems.Add([pscustomobject]@{
                    id = "org:$safeName"; label = "桌面整理: $($fi.Name)"
                    originalPath = $fp; quarantinedPath = $dstPath; sizeGB = $szGB
                })
            } elseif ($Mode -eq 'recycle') {
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($fp, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
            } else {
                Remove-Item -LiteralPath $fp -Force -ErrorAction Stop
            }
            $doneCnt++; $totalGB += $szGB
        } catch { $skipped++ }
    }
    if ($Mode -eq 'quarantine' -and $movedItems.Count -gt 0) {
        $qIndexPath = Join-Path $historyDir 'quarantine-index.json'
        $batches = New-Object System.Collections.Generic.List[object]
        if (Test-Path -LiteralPath $qIndexPath) {
            try {
                $rawQ = [System.IO.File]::ReadAllText($qIndexPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                foreach ($qb in $rawQ) { if ($qb -and $qb.id) { $batches.Add($qb) } }
            } catch {}
        }
        $batches.Add([pscustomobject]@{
            id = $batchId; timestamp = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            dir = $batchDir; itemCount = $movedItems.Count
            totalGB = [math]::Round($totalGB, 3); retentionDays = $qRetDays
            items = $movedItems.ToArray()
        })
        [System.IO.File]::WriteAllText($qIndexPath, (ConvertTo-Json -InputObject @($batches.ToArray()) -Depth 6), [System.Text.UTF8Encoding]::new($false))
    }
    if (-not $Quiet) {
        $mLbl = switch ($Mode) { 'recycle' { '移至回收站' } 'permanent' { '永久清除' } default { '移入软隔离' } }
        Write-Host ("桌面整理清理完成（{0}）：{1} 个文件（{2:N3} GB），跳过 {3} 个。" -f $mLbl, $doneCnt, $totalGB, $skipped) -ForegroundColor Green
    }
    exit 0
}

if ($Action -eq 'archive') {
    if ([string]::IsNullOrWhiteSpace($FilesFile) -or -not (Test-Path -LiteralPath $FilesFile)) {
        throw '请指定有效的 -FilesFile'
    }
    $desktopPath = Join-Path $env:USERPROFILE 'Desktop'
    $destRoot = if ($DestMode -eq 'desktop') { $desktopPath } elseif ($DestMode -eq 'user-libs') { $env:USERPROFILE } else { Resolve-NonCRoot -Requested $TargetRoot }
    $rawSel = [System.IO.File]::ReadAllText($FilesFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    $selected = New-Object System.Collections.Generic.List[string]
    foreach ($rs in $rawSel) { if (-not [string]::IsNullOrWhiteSpace([string]$rs)) { $selected.Add([string]$rs) } }
    $batchId = 'org-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    $dateFolder = Get-Date -Format 'yyyy-MM-dd'
    $userLibMap = @{
        images     = $(if ([Environment]::GetFolderPath('MyPictures')) { [Environment]::GetFolderPath('MyPictures') } else { Join-Path $env:USERPROFILE 'Pictures' })
        documents  = $(if ([Environment]::GetFolderPath('MyDocuments')) { [Environment]::GetFolderPath('MyDocuments') } else { Join-Path $env:USERPROFILE 'Documents' })
        video      = $(if ([Environment]::GetFolderPath('MyVideos')) { [Environment]::GetFolderPath('MyVideos') } else { Join-Path $env:USERPROFILE 'Videos' })
        music      = $(if ([Environment]::GetFolderPath('MyMusic')) { [Environment]::GetFolderPath('MyMusic') } else { Join-Path $env:USERPROFILE 'Music' })
        projects   = (Join-Path $env:USERPROFILE 'Projects')
        installers = (Join-Path (Join-Path $env:USERPROFILE 'Downloads') 'Application')
        archives   = (Join-Path (Join-Path $env:USERPROFILE 'Downloads') 'Archives')
        others     = (Join-Path (Join-Path $env:USERPROFILE 'Downloads') 'Others')
    }
    $groupLabels = if ($DestMode -eq 'desktop') {
        @{
            installers = 'Application'; archives = 'Archives'; images = 'Pictures'
            documents = 'Documents'; video = 'Video'; music = 'Music'
            projects = 'Project'; others = 'Others'
        }
    } else {
        @{
            installers = '安装包'; archives = '压缩包'; images = '图片'
            documents = '文档'; video = '视频'; music = '音频'
            projects = '项目代码'; others = '其他'
        }
    }
    $allowedRoots = @(
        (Join-Path $env:USERPROFILE 'Downloads').ToLowerInvariant(),
        $desktopPath.ToLowerInvariant()
    )
    $moved = New-Object System.Collections.Generic.List[object]
    $totalBytes = 0L; $skipped = 0

    foreach ($fpRaw in $selected) {
        $fp = ([string]$fpRaw).Trim()
        if ([string]::IsNullOrWhiteSpace($fp) -or -not (Test-Path -LiteralPath $fp -PathType Leaf)) { $skipped++; continue }
        $low = $fp.ToLowerInvariant()
        $inAllowed = $false
        foreach ($ar in $allowedRoots) { if ($low.StartsWith($ar + '\')) { $inAllowed = $true; break } }
        if (-not $inAllowed) { $skipped++; continue }

        try {
            $fi = Get-Item -LiteralPath $fp -Force -ErrorAction Stop
            if (($fi.Attributes -band [System.IO.FileAttributes]::System) -ne 0) { $skipped++; continue }
            $grp = Get-FileGroup -Ext $fi.Extension
            $grpName = if ($groupLabels.ContainsKey($grp)) { $groupLabels[$grp] } else { $groupLabels['others'] }
            $grpDir = if ($DestMode -eq 'desktop') {
                Join-Path $desktopPath $grpName
            } elseif ($DestMode -eq 'user-libs') {
                if ($userLibMap.ContainsKey($grp)) { $userLibMap[$grp] } else { $userLibMap['others'] }
            } else {
                Join-Path (Join-Path $destRoot $dateFolder) $grpName
            }
            if (-not (Test-Path -LiteralPath $grpDir)) { New-Item -ItemType Directory -Path $grpDir -Force | Out-Null }
            $dstPath = Join-Path $grpDir $fi.Name
            if ($dstPath.Equals($fp, [StringComparison]::OrdinalIgnoreCase)) { $skipped++; continue }
            if (Test-Path -LiteralPath $dstPath) {
                $base = [System.IO.Path]::GetFileNameWithoutExtension($fi.Name)
                $ext = $fi.Extension
                $i = 1
                while (Test-Path -LiteralPath $dstPath) { $dstPath = Join-Path $grpDir "$base ($i)$ext"; $i++ }
            }
            $sz = $fi.Length
            $srcRoot = [System.IO.Path]::GetPathRoot($fp).ToLowerInvariant()
            $dstRoot = [System.IO.Path]::GetPathRoot($dstPath).ToLowerInvariant()
            if ($srcRoot -eq $dstRoot) {
                Move-Item -LiteralPath $fp -Destination $dstPath -Force -ErrorAction Stop
            } else {
                Copy-Item -LiteralPath $fp -Destination $dstPath -Force -ErrorAction Stop
                Remove-Item -LiteralPath $fp -Force -ErrorAction Stop
            }
            $moved.Add([pscustomobject]@{
                name = $fi.Name; group = $grp; sizeMB = [math]::Round($sz / 1MB, 2)
                originalPath = $fp; archivedPath = $dstPath
            })
            $totalBytes += $sz
        } catch {
            $skipped++
        }
    }

    if ($moved.Count -gt 0) {
        $batches = New-Object System.Collections.Generic.List[object]
        foreach ($eb in (Load-Batches)) { if ($eb -and $eb.id) { $batches.Add($eb) } }
        $targetDisplay = if ($DestMode -eq 'desktop') { "$desktopPath\ (分类目录)" } elseif ($DestMode -eq 'user-libs') { "系统用户目录 (图片/文档/视频/音乐…)" } else { Join-Path $destRoot $dateFolder }
        $batches.Add([pscustomobject]@{
            id = $batchId
            timestamp = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            destMode = $DestMode
            targetDir = $targetDisplay
            itemCount = $moved.Count
            totalMB = [math]::Round($totalBytes / 1MB, 1)
            items = $moved.ToArray()
        })
        Save-Batches $batches
    }
    if (-not $Quiet) {
        $disp = if ($DestMode -eq 'desktop') { "$desktopPath\ (分类目录)" } elseif ($DestMode -eq 'user-libs') { "系统用户目录 (图片/文档/视频/音乐…)" } else { Join-Path $destRoot $dateFolder }
        Write-Host ("归位完成：已安全整理 {0} 个文件（{1:N1} MB）至 {2}，跳过 {3} 个。" -f $moved.Count, ($totalBytes / 1MB), $disp, $skipped) -ForegroundColor Green
    }
    exit 0
}

# === 只读扫描 Downloads 与 Desktop ===
$started = Get-Date
$scanDirs = @(
    @{ source = 'Downloads'; path = (Join-Path $env:USERPROFILE 'Downloads') },
    @{ source = 'Desktop';   path = (Join-Path $env:USERPROFILE 'Desktop') }
)
$allFiles = New-Object System.Collections.Generic.List[object]
$sizeGroups = @{}
$now = Get-Date

foreach ($sd in $scanDirs) {
    if (-not (Test-Path -LiteralPath $sd.path)) { continue }
    foreach ($f in (Get-ChildItem -LiteralPath $sd.path -File -Force -ErrorAction SilentlyContinue)) {
        if ($f.Name -in @('desktop.ini','thumbs.db','Thumbs.db')) { continue }
        if ($f.Extension -in @('.lnk','.url','.ini','.tmp')) { continue }
        if (($f.Attributes -band [System.IO.FileAttributes]::Hidden) -ne 0) { continue }
        if (($f.Attributes -band [System.IO.FileAttributes]::System) -ne 0) { continue }
        if (($f.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
        $sz = [int64]$f.Length
        $daysAgo = [int][math]::Max(0, [math]::Floor(($now - $f.LastWriteTime).TotalDays))
        $grp = Get-FileGroup -Ext $f.Extension
        $tags = New-Object System.Collections.Generic.List[string]
        $tags.Add($grp)
        if ($sz -ge ($LargeMB * 1MB)) { $tags.Add('large') }
        if ($daysAgo -ge $StaleDays) { $tags.Add('stale') }

        $rec = [pscustomobject]@{
            name      = $f.Name
            source    = $sd.source
            path      = $f.FullName
            group     = $grp
            sizeBytes = $sz
            sizeMB    = [math]::Round($sz / 1MB, 2)
            lastWrite = $f.LastWriteTime.ToString('yyyy-MM-dd')
            daysAgo   = $daysAgo
            isLarge   = ($sz -ge ($LargeMB * 1MB))
            isStale   = ($daysAgo -ge $StaleDays)
            isDup     = $false
            dupGroup  = ''
            tags      = $tags.ToArray()
        }
        $allFiles.Add($rec)
        if ($sz -ge 1024) {
            if (-not $sizeGroups.ContainsKey($sz)) { $sizeGroups[$sz] = New-Object System.Collections.Generic.List[object] }
            $sizeGroups[$sz].Add($rec)
        }
    }
}

# 仅对同大小候选文件做轻量 SHA-256 重复检测
$dupCount = 0
foreach ($kv in $sizeGroups.GetEnumerator()) {
    if ($kv.Value.Count -lt 2) { continue }
    $hashMap = @{}
    foreach ($rec in $kv.Value) {
        if ($rec.sizeBytes -gt 500MB) { continue }
        try {
            $h = (Get-FileHash -LiteralPath $rec.path -Algorithm SHA256 -ErrorAction Stop).Hash.Substring(0, 12)
            if (-not $hashMap.ContainsKey($h)) { $hashMap[$h] = New-Object System.Collections.Generic.List[object] }
            $hashMap[$h].Add($rec)
        } catch {}
    }
    foreach ($hk in $hashMap.Keys) {
        if ($hashMap[$hk].Count -ge 2) {
            foreach ($rec in $hashMap[$hk]) {
                $rec.isDup = $true
                $rec.dupGroup = $hk
                $rec.tags = @($rec.tags) + @('duplicate')
                $dupCount++
            }
        }
    }
}

$sorted = @($allFiles | Sort-Object -Property sizeBytes -Descending | Select-Object -First 200)
$elapsedMs = [int]((Get-Date) - $started).TotalMilliseconds
$summary = [ordered]@{
    installers = @($sorted | Where-Object { $_.group -eq 'installers' }).Count
    archives   = @($sorted | Where-Object { $_.group -eq 'archives' }).Count
    images     = @($sorted | Where-Object { $_.group -eq 'images' }).Count
    documents  = @($sorted | Where-Object { $_.group -eq 'documents' }).Count
    video      = @($sorted | Where-Object { $_.group -eq 'video' }).Count
    music      = @($sorted | Where-Object { $_.group -eq 'music' }).Count
    projects   = @($sorted | Where-Object { $_.group -eq 'projects' }).Count
    large      = @($sorted | Where-Object { $_.isLarge }).Count
    stale      = @($sorted | Where-Object { $_.isStale }).Count
    duplicates = $dupCount
}
$payload = [ordered]@{
    scannedAt  = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    durationMs = $elapsedMs
    totalCount = $sorted.Count
    totalMB    = [math]::Round((($sorted | Measure-Object -Property sizeMB -Sum).Sum), 1)
    summary    = $summary
    items      = $sorted
}
[System.IO.File]::WriteAllText($scanOutPath, ($payload | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
if (-not $Quiet) {
    Write-Host ("归位扫描完成：{0} 个文件（{1:N1} MB，重复 {2}），耗时 {3}ms" -f $payload.totalCount, $payload.totalMB, $dupCount, $elapsedMs) -ForegroundColor Green
}
