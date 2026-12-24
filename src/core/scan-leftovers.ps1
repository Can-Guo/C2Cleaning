#requires -Version 5.1
<#
  C2Cleaning 卸载残留雷达（只读扫描 + 仅走软隔离清除）
  路径约定：位于 <repo>/src/core/scan-leftovers.ps1
#>
[CmdletBinding()]
param(
    [ValidateSet('scan','clean')]
    [string]$Action = 'scan',
    [ValidateSet('quarantine','recycle','permanent')]
    [string]$Mode = 'quarantine',
    [string]$PathsFile = '',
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
$outPath = Join-Path $historyDir 'last-leftovers.json'

# 读取软隔离配置（仅允许非 C 盘）
$qRetentionDays = 7
$qRootCustom = ''
$protectPaths = @()
if (Test-Path -LiteralPath $configPath) {
    try {
        $cfg = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($cfg.quarantine) {
            if ($null -ne $cfg.quarantine.retentionDays -and [int]$cfg.quarantine.retentionDays -ge 1) {
                $qRetentionDays = [int]$cfg.quarantine.retentionDays
            }
            if ($cfg.quarantine.rootDir) { $qRootCustom = [string]$cfg.quarantine.rootDir }
        }
        if ($cfg.protectPaths) {
            $protectPaths = @($cfg.protectPaths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { [string]$_ })
        }
    } catch {}
}

function Normalize-Token {
    param([string]$S)
    if ([string]::IsNullOrWhiteSpace($S)) { return '' }
    return (($S.ToLowerInvariant()) -replace '[^a-z0-9\u4e00-\u9fa5]', '')
}

# 收集系统/常用运行时白名单（绝不误报）
$whitelistTokens = @(
    'microsoft','windows','packages','temp','cache','crashdumps','connecteddevicesplatform',
    'd3dscache','diagnostics','iconcache','intel','amd','nvidia','realtek','adobe','google',
    'mozilla','edge','chrome','programs','pip','uv','npm','npmcache','pnpm','pnpmcache','yarn',
    'cargo','rustup','dotnet','nuget','python','nodejs','java','openjdk','git','github','vscode',
    'code','cursor','windsurf','antigravity','c2cleaning','c2cleaningquarantine','speech','squirreltemp',
    'virtualstore','applicationdata','history','low','cefsharp','fontconfig','gtk','qt','electron',
    'webview2','directx','vulkan','opengl','com','common','default','public','system','drivers',
    'defender','onedrive','teams','outlook','office','powertoys','winget','wsl','docker','podman'
)

# 收集已安装软件（注册表 Uninstall）
$installedTokens = New-Object System.Collections.Generic.HashSet[string]
$installedNames = New-Object System.Collections.Generic.List[string]
$regPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
foreach ($rp in $regPaths) {
    try {
        foreach ($item in (Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue)) {
            foreach ($field in @($item.DisplayName, $item.Publisher)) {
                $t = Normalize-Token ([string]$field)
                if ($t.Length -ge 3) {
                    $null = $installedTokens.Add($t)
                    if ($field -eq $item.DisplayName) { $installedNames.Add($t) }
                }
            }
            if ($item.InstallLocation) {
                try {
                    $leaf = Split-Path -Leaf ([string]$item.InstallLocation)
                    $lt = Normalize-Token $leaf
                    if ($lt.Length -ge 3) { $null = $installedTokens.Add($lt) }
                } catch {}
            }
        }
    } catch {}
}

# 收集当前运行中的进程名
$runningTokens = New-Object System.Collections.Generic.HashSet[string]
try {
    foreach ($pr in (Get-Process -ErrorAction SilentlyContinue)) {
        $pt = Normalize-Token ([string]$pr.ProcessName)
        if ($pt.Length -ge 3) { $null = $runningTokens.Add($pt) }
    }
} catch {}

function Test-TokenMatch {
    param([string]$FolderToken, $TokenSet)
    if ($FolderToken.Length -lt 3) { return $true }
    foreach ($t in $TokenSet) {
        if ($t.Length -lt 3) { continue }
        if ($FolderToken -eq $t) { return $true }
        if ($FolderToken.Length -ge 4 -and $t.Length -ge 4) {
            if ($t.Contains($FolderToken) -or $FolderToken.Contains($t)) { return $true }
        }
    }
    return $false
}

function Get-DirStatsFast {
    param([string]$DirPath, [int]$MaxFiles = 4000)
    $bytes = 0L; $count = 0; $newest = [datetime]::MinValue; $truncated = $false
    try {
        $dInfo = [System.IO.DirectoryInfo]::new($DirPath)
        $newest = $dInfo.LastWriteTime
        $stack = New-Object System.Collections.Generic.Stack[System.IO.DirectoryInfo]
        $stack.Push($dInfo)
        while ($stack.Count -gt 0) {
            $cur = $stack.Pop()
            try {
                foreach ($f in $cur.EnumerateFiles()) {
                    $count++
                    $bytes += $f.Length
                    if ($f.LastWriteTime -gt $newest) { $newest = $f.LastWriteTime }
                    if ($count -ge $MaxFiles) { $truncated = $true; break }
                }
                if ($truncated) { break }
                foreach ($sub in $cur.EnumerateDirectories()) {
                    if (($sub.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    $stack.Push($sub)
                }
            } catch {}
        }
    } catch {}
    return @{ bytes = $bytes; count = $count; newest = $newest; truncated = $truncated }
}

if ($Action -eq 'clean') {
    if ([string]::IsNullOrWhiteSpace($PathsFile) -or -not (Test-Path -LiteralPath $PathsFile)) {
        throw '请指定有效的 -PathsFile'
    }
    $rawTargets = [System.IO.File]::ReadAllText($PathsFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    $targets = New-Object System.Collections.Generic.List[string]
    foreach ($rt in $rawTargets) { if (-not [string]::IsNullOrWhiteSpace([string]$rt)) { $targets.Add([string]$rt) } }
    $appDataBase = ([System.IO.Path]::Combine($env:USERPROFILE, 'AppData')).ToLowerInvariant()

    # 解析软隔离根目录（严格非 C 盘）
    $qRootValid = $false
    if (-not [string]::IsNullOrWhiteSpace($qRootCustom)) {
        $qt = $qRootCustom.Trim().Trim('"')
        if ($qt -match '^([A-Za-z]):\\' -and ($matches[1].ToUpperInvariant() -ne 'C') -and (Test-Path -LiteralPath ($matches[1] + ':\'))) {
            $qRootCustom = $qt; $qRootValid = $true
        }
    }
    $qRootDir = if ($qRootValid) { $qRootCustom } else {
        $alt = [System.IO.DriveInfo]::GetDrives() |
            Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' -and $_.Name -notmatch '^C:' } |
            Sort-Object -Property AvailableFreeSpace -Descending |
            Select-Object -First 1
        if ($alt) { Join-Path ($alt.Name.TrimEnd('\')) 'C2Cleaning_Quarantine' } else { Join-Path $historyDir 'quarantine' }
    }
    $batchId = 'leftover-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    $batchDir = Join-Path $qRootDir $batchId
    $movedItems = New-Object System.Collections.Generic.List[object]
    $doneCnt = 0; $skipped = 0; $totalGB = 0.0
    if ($Mode -eq 'recycle') { Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction SilentlyContinue }

    foreach ($p in $targets) {
        $fp = ([string]$p).Trim()
        if ([string]::IsNullOrWhiteSpace($fp) -or -not (Test-Path -LiteralPath $fp)) { $skipped++; continue }
        # 安全护栏 1：必须在 %USERPROFILE%\AppData\ 下
        if (-not $fp.ToLowerInvariant().StartsWith($appDataBase + '\')) { $skipped++; continue }
        # 安全护栏 2：命中保护路径则跳过
        $isProt = $false
        foreach ($pp in $protectPaths) { if ($fp.IndexOf($pp, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $isProt = $true; break } }
        if ($isProt) { $skipped++; continue }
        # 安全护栏 3：如果当前有匹配进程运行，绝不移动/删除
        $leaf = Split-Path -Leaf $fp
        $tok = Normalize-Token $leaf
        if (($whitelistTokens -contains $tok) -or (Test-TokenMatch -FolderToken $tok -TokenSet $runningTokens)) {
            $skipped++; continue
        }
        $stats = Get-DirStatsFast -DirPath $fp -MaxFiles 3000
        $szGB = [math]::Round($stats.bytes / 1GB, 4)
        try {
            if ($Mode -eq 'quarantine') {
                if (-not (Test-Path -LiteralPath $batchDir)) { New-Item -ItemType Directory -Path $batchDir -Force | Out-Null }
                $safeName = ($leaf -replace '[^A-Za-z0-9._\-\u4e00-\u9fa5]', '_') + '_' + ([guid]::NewGuid().ToString('N').Substring(0, 4))
                $dstPath = Join-Path $batchDir $safeName
                Copy-Item -LiteralPath $fp -Destination $dstPath -Recurse -Force -ErrorAction Stop
                Remove-Item -LiteralPath $fp -Recurse -Force -ErrorAction Stop
                $movedItems.Add([pscustomobject]@{
                    id = "leftover:$safeName"; label = "卸载残留: $leaf"
                    originalPath = $fp; quarantinedPath = $dstPath; sizeGB = $szGB
                })
            } elseif ($Mode -eq 'recycle') {
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($fp, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
            } else {
                Remove-Item -LiteralPath $fp -Recurse -Force -ErrorAction Stop
            }
            $doneCnt++
            $totalGB += $szGB
        } catch {
            $skipped++
        }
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
            id = $batchId
            timestamp = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            dir = $batchDir
            itemCount = $movedItems.Count
            totalGB = [math]::Round($totalGB, 3)
            retentionDays = $qRetentionDays
            items = $movedItems.ToArray()
        })
        [System.IO.File]::WriteAllText($qIndexPath, (ConvertTo-Json -InputObject @($batches.ToArray()) -Depth 6), [System.Text.UTF8Encoding]::new($false))
    }

    if (-not $Quiet) {
        $mLbl = switch ($Mode) { 'recycle' { '移至回收站' } 'permanent' { '永久清除' } default { '移入软隔离' } }
        Write-Host ("卸载残留处理完成（{0}）：{1} 项（{2:N3} GB），跳过 {3} 项。" -f $mLbl, $doneCnt, $totalGB, $skipped) -ForegroundColor Green
    }
    exit 0
}

# === 只读扫描 ===
$started = Get-Date
$roots = @(
    @{ name = 'Local';    path = $env:LOCALAPPDATA },
    @{ name = 'Roaming';  path = $env:APPDATA },
    @{ name = 'LocalLow'; path = (Join-Path $env:USERPROFILE 'AppData\LocalLow') }
)
$candidates = New-Object System.Collections.Generic.List[object]
$now = Get-Date

foreach ($rt in $roots) {
    if (-not $rt.path -or -not (Test-Path -LiteralPath $rt.path)) { continue }
    $dirs = Get-ChildItem -LiteralPath $rt.path -Directory -Force -ErrorAction SilentlyContinue
    foreach ($d in $dirs) {
        if (($d.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
        $name = $d.Name
        if ($name -match '^[{\.]' -or $name -match '^(Temp|Cache|Packages|Microsoft|Windows|Program)' ) { continue }
        $tok = Normalize-Token $name
        if ($tok.Length -lt 3) { continue }
        if ($whitelistTokens -contains $tok) { continue }
        $isProt = $false
        foreach ($pp in $protectPaths) { if ($d.FullName.IndexOf($pp, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $isProt = $true; break } }
        if ($isProt) { continue }

        # 只要匹配运行中进程或已安装程序，直接跳过（绝不碰仍在使用的软件）
        if (Test-TokenMatch -FolderToken $tok -TokenSet $runningTokens) { continue }
        if (Test-TokenMatch -FolderToken $tok -TokenSet $installedTokens) { continue }

        $stats = Get-DirStatsFast -DirPath $d.FullName -MaxFiles 2500
        $sizeMB = [math]::Round($stats.bytes / 1MB, 1)
        if ($sizeMB -lt 0.5) { continue }
        $daysAgo = [int][math]::Max(0, [math]::Floor(($now - $stats.newest).TotalDays))

        $reasons = New-Object System.Collections.Generic.List[string]
        $reasons.Add('未在注册表已安装列表中匹配到')
        $reasons.Add('当前无匹配进程运行')
        if ($daysAgo -ge 180) {
            $reasons.Add("超过 $daysAgo 天未修改（≥180 天）")
            $conf = 'high'
        } elseif ($daysAgo -ge 90) {
            $reasons.Add("已 $daysAgo 天未修改（90–179 天）")
            $conf = if ($sizeMB -ge 5) { 'high' } else { 'medium' }
        } elseif ($daysAgo -ge 30) {
            $reasons.Add("距上次修改 $daysAgo 天（30–89 天）")
            $conf = 'medium'
        } else {
            $reasons.Add("近期有修改（$daysAgo 天前），请谨慎核对")
            $conf = 'low'
        }
        if ($stats.truncated) { $reasons.Add('目录文件较多，大小按前 2500 项估算') }

        $candidates.Add([pscustomobject]@{
            name       = $name
            scope      = $rt.name
            path       = $d.FullName
            sizeMB     = $sizeMB
            sizeGB     = [math]::Round($stats.bytes / 1GB, 3)
            lastWrite  = $stats.newest.ToString('yyyy-MM-dd')
            daysAgo    = $daysAgo
            confidence = $conf
            reasons    = $reasons.ToArray()
        })
    }
}

$rank = @{ high = 0; medium = 1; low = 2 }
$sorted = @($candidates | Sort-Object @{ Expression = { $rank[$_.confidence] } }, @{ Expression = { -$_.sizeGB } } | Select-Object -First 80)
$elapsedMs = [int]((Get-Date) - $started).TotalMilliseconds
$payload = [ordered]@{
    scannedAt  = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    durationMs = $elapsedMs
    totalCount = $sorted.Count
    highCount  = @($sorted | Where-Object { $_.confidence -eq 'high' }).Count
    medCount   = @($sorted | Where-Object { $_.confidence -eq 'medium' }).Count
    lowCount   = @($sorted | Where-Object { $_.confidence -eq 'low' }).Count
    totalMB    = [math]::Round((($sorted | Measure-Object -Property sizeMB -Sum).Sum), 1)
    items      = $sorted
}
[System.IO.File]::WriteAllText($outPath, ($payload | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
if (-not $Quiet) {
    Write-Host ("卸载残留雷达扫描完成：{0} 项（高 {1} / 中 {2} / 低 {3}），耗时 {4}ms" -f $payload.totalCount, $payload.highCount, $payload.medCount, $payload.lowCount, $elapsedMs) -ForegroundColor Green
}
