#requires -Version 5.1
<#
  C2Cleaning 开发者/AI 缓存迁出与系统大户只读体检向导（v2.0.0）
  - 严格只读：绝不自动修改环境变量、关闭休眠或压缩虚拟磁盘
  - 输出一键复制的治本建议命令到 <repo>/history/last-migration.json
#>
[CmdletBinding()]
param([switch]$Quiet)

$ErrorActionPreference = 'Continue'
$coreDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($coreDir)) {
    try { $coreDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $coreDir = (Get-Location).Path }
}
$rootDir = Split-Path -Parent (Split-Path -Parent $coreDir)
$historyDir = Join-Path $rootDir 'history'
if (-not (Test-Path -LiteralPath $historyDir)) { New-Item -ItemType Directory -Path $historyDir -Force | Out-Null }

# 自动推荐非 C 盘的最大空闲盘符作为迁移目标
$targetDrive = 'D:'
try {
    $best = [System.IO.DriveInfo]::GetDrives() |
        Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' -and $_.Name -notmatch '^C:' } |
        Sort-Object -Property AvailableFreeSpace -Descending |
        Select-Object -First 1
    if ($best) { $targetDrive = $best.Name.TrimEnd('\') }
} catch {}

function Get-DirSizeGB {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -ErrorAction SilentlyContinue)) { return -1.0 }
    try {
        $s = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        if ($null -eq $s) { return 0.0 }
        return [math]::Round($s / 1GB, 3)
    } catch { return 0.0 }
}

$findings = New-Object System.Collections.Generic.List[object]

# 1. hiberfil.sys（休眠文件）
try {
    $hfPath = 'C:\hiberfil.sys'
    $hfItem = Get-Item -LiteralPath $hfPath -Force -ErrorAction SilentlyContinue
    if ($hfItem) {
        $findings.Add([pscustomobject]@{
            id      = 'hiberfil'
            title   = 'Windows 休眠文件 (hiberfil.sys)'
            path    = $hfPath
            sizeGB  = [math]::Round($hfItem.Length / 1GB, 2)
            risk    = 'caution'
            advice  = '若不使用休眠功能，可关闭休眠（同时关闭快速启动）或缩减体积至内存 20%–40%（管理员 CMD/PowerShell）'
            command = 'powercfg /h off'
        })
    }
} catch {}

# 2. pagefile.sys 位置检查
try {
    $pf = Get-Item -LiteralPath 'C:\pagefile.sys' -Force -ErrorAction SilentlyContinue
    if ($pf) {
        $findings.Add([pscustomobject]@{
            id      = 'pagefile'
            title   = '虚拟内存页面文件 (C:\pagefile.sys)'
            path    = 'C:\pagefile.sys'
            sizeGB  = [math]::Round($pf.Length / 1GB, 2)
            risk    = 'caution'
            advice  = "可在「系统属性 → 高级 → 性能设置 → 虚拟内存」中将页面文件迁至 $targetDrive 盘以释放 C 盘空间"
            command = 'SystemPropertiesPerformance.exe'
        })
    }
} catch {}

# 3. 开发者 / AI 缓存迁出建议（只读检测）
$devChecks = @(
    @{ id = 'uv';    title = 'uv 包缓存';         path = (Join-Path $env:LOCALAPPDATA 'uv\cache');          cmd = "setx UV_CACHE_DIR `"$targetDrive\DevCache\uv`"" },
    @{ id = 'pip';   title = 'pip 缓存';          path = (Join-Path $env:LOCALAPPDATA 'pip\cache');         cmd = "setx PIP_CACHE_DIR `"$targetDrive\DevCache\pip`"" },
    @{ id = 'npm';   title = 'npm 缓存';          path = (Join-Path $env:LOCALAPPDATA 'npm-cache');         cmd = "npm config set cache `"$targetDrive\DevCache\npm`" --global" },
    @{ id = 'pnpm';  title = 'pnpm store';        path = (Join-Path $env:LOCALAPPDATA 'pnpm\store');        cmd = "pnpm config set store-dir `"$targetDrive\DevCache\pnpm-store`" --global" },
    @{ id = 'hf';    title = 'HuggingFace 缓存';  path = (Join-Path $env:USERPROFILE '.cache\huggingface'); cmd = "setx HF_HOME `"$targetDrive\AI\huggingface`"" },
    @{ id = 'ollama';title = 'Ollama 模型目录';   path = (Join-Path $env:USERPROFILE '.ollama\models');     cmd = "setx OLLAMA_MODELS `"$targetDrive\AI\ollama-models`"" }
)
foreach ($dc in $devChecks) {
    $sz = Get-DirSizeGB $dc.path
    if ($sz -ge 0.1) {
        $findings.Add([pscustomobject]@{
            id      = $dc.id
            title   = $dc.title
            path    = $dc.path
            sizeGB  = $sz
            risk    = 'low'
            advice  = "建议将环境变量/缓存目录永久迁至 $targetDrive 盘（一次设置，长期治本；迁移前请先退出对应程序）"
            command = $dc.cmd
        })
    }
}

# 4. WSL2 / Docker Desktop vhdx 虚拟盘体检（只读检测）
$vhdxHits = New-Object System.Collections.Generic.List[object]
foreach ($base in @(
    (Join-Path $env:LOCALAPPDATA 'Packages'),
    (Join-Path $env:LOCALAPPDATA 'Docker\wsl')
)) {
    if (Test-Path -LiteralPath $base -ErrorAction SilentlyContinue) {
        Get-ChildItem -LiteralPath $base -Recurse -Filter '*.vhdx' -File -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.Length -ge 200MB) {
                $vhdxHits.Add($_)
            }
        }
    }
}
foreach ($vf in $vhdxHits) {
    $findings.Add([pscustomobject]@{
        id      = ('vhdx-' + $vf.BaseName)
        title   = "WSL2 / Docker 虚拟盘 ($($vf.Name))"
        path    = $vf.FullName
        sizeGB  = [math]::Round($vf.Length / 1GB, 2)
        risk    = 'high'
        advice  = '虚拟盘删除文件后不会自动缩小。请先执行 wsl --shutdown，再在管理员 PowerShell 中用 diskpart 压缩（操作前务必备份！）'
        command = "wsl --shutdown; diskpart"
    })
}

$result = [ordered]@{
    timestamp   = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    targetDrive = $targetDrive
    count       = $findings.Count
    findings    = @($findings | Sort-Object -Property sizeGB -Descending)
}
$outPath = Join-Path $historyDir 'last-migration.json'
[System.IO.File]::WriteAllText($outPath, ($result | ConvertTo-Json -Depth 5), [System.Text.UTF8Encoding]::new($false))

if (-not $Quiet) {
    Write-Host ("治本迁移体检完成：发现 {0} 项可优化大户（推荐目标盘 {1}）" -f $findings.Count, $targetDrive) -ForegroundColor Green
}
