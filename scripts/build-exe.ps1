#requires -Version 5.1
<#
  构建 C2Cleaning 单文件便携版 EXE 与 ZIP 发布包（零第三方依赖，使用系统自带 .NET csc.exe）
  输出：
    dist/C2Cleaning-v<version>-win-x64.exe
    dist/C2Cleaning-v<version>-portable.zip
    dist/SHA256SUMS.txt
#>
[CmdletBinding()]
param(
    [string]$Version = '2.3.2'
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$scriptsDir = $PSScriptRoot
$rootDir = Split-Path -Parent $scriptsDir
$distDir = Join-Path $rootDir 'dist'
$stageDir = Join-Path $env:TEMP ('c2c_release_stage_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'

if (-not (Test-Path -LiteralPath $csc)) {
    throw "未找到 .NET Framework C# 编译器：$csc"
}

if (Test-Path -LiteralPath $distDir) { Remove-Item -LiteralPath $distDir -Recurse -Force }
New-Item -ItemType Directory -Path $distDir -Force | Out-Null
New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

try {
    # 仅打包干净的运行文件（排除 logs/history/dashboard-data.js/.git/tests）
    $includeFiles = @(
        '打开可视化控制台.cmd',
        '启动C盘清理.cmd',
        'config.json',
        'LICENSE',
        'README.md',
        'src\ui\dashboard.html',
        'src\core\cleanup-user.ps1',
        'src\core\cleanup-system.ps1',
        'src\core\cleanup-periodic.ps1',
        'src\core\build-dashboard.ps1',
        'src\core\scan-radar.ps1',
        'src\core\scan-dupes.ps1',
        'src\core\check-conflicts.ps1',
        'src\core\scan-migration.ps1',
        'src\core\scan-leftovers.ps1',
        'src\core\organize-files.ps1',
        'src\core\restore-point.ps1',
        'src\core\quarantine.ps1',
        'scripts\start-ui.ps1',
        'scripts\start-cleanup.ps1',
        'scripts\install-task.ps1'
    )
    foreach ($rel in $includeFiles) {
        $src = Join-Path $rootDir $rel
        if (-not (Test-Path -LiteralPath $src)) { throw "缺少必需文件：$src" }
        $dst = Join-Path $stageDir $rel
        $dstDir = Split-Path -Parent $dst
        if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Path $dstDir -Force | Out-Null }
        Copy-Item -LiteralPath $src -Destination $dst -Force
    }

    # 复制插件化规则库 rules/*.json
    $rulesSrcDir = Join-Path $rootDir 'rules'
    if (Test-Path -LiteralPath $rulesSrcDir) {
        $rulesDstDir = Join-Path $stageDir 'rules'
        New-Item -ItemType Directory -Path $rulesDstDir -Force | Out-Null
        Get-ChildItem -LiteralPath $rulesSrcDir -Filter '*.json' -File | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $rulesDstDir $_.Name) -Force
        }
    }

    # 复制文档截图
    $imgSrcDir = Join-Path $rootDir 'docs\images'
    if (Test-Path -LiteralPath $imgSrcDir) {
        $imgDstDir = Join-Path $stageDir 'docs\images'
        New-Item -ItemType Directory -Path $imgDstDir -Force | Out-Null
        Get-ChildItem -LiteralPath $imgSrcDir -File | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $imgDstDir $_.Name) -Force
        }
    }

    $zipName = "C2Cleaning-v$Version-portable.zip"
    $zipPath = Join-Path $distDir $zipName
    [System.IO.Compression.ZipFile]::CreateFromDirectory($stageDir, $zipPath, [System.IO.Compression.CompressionLevel]::Optimal, $false)

    $exeName = "C2Cleaning-v$Version-win-x64.exe"
    $exePath = Join-Path $distDir $exeName
    $csSrc = [System.IO.File]::ReadAllText((Join-Path $rootDir 'src\launcher\Program.cs'), [System.Text.Encoding]::UTF8)
    $cleanVer = $Version.TrimStart('v')
    $asmVer = ($cleanVer -split '\.')[0..2] -join '.'
    $csSrc = $csSrc -replace 'AssemblyVersion\("[^"]+"\)', "AssemblyVersion(`"$asmVer.0`")"
    $csSrc = $csSrc -replace 'AssemblyFileVersion\("[^"]+"\)', "AssemblyFileVersion(`"$asmVer.0`")"
    $csSrc = $csSrc -replace 'AppVersion = "[^"]+";', "AppVersion = `"$cleanVer`";"
    $tmpCs = Join-Path $stageDir 'Program.cs'
    [System.IO.File]::WriteAllText($tmpCs, $csSrc, [System.Text.UTF8Encoding]::new($false))

    & $csc /nologo /target:winexe /optimize+ /platform:anycpu `
        "/out:$exePath" `
        "/resource:$zipPath,C2Cleaning.payload.zip" `
        /r:System.IO.Compression.dll `
        /r:System.IO.Compression.FileSystem.dll `
        /r:System.Windows.Forms.dll `
        $tmpCs
    if ($LASTEXITCODE -ne 0) { throw "csc.exe 编译失败 (exit=$LASTEXITCODE)" }

    $checksums = New-Object System.Collections.Generic.List[string]
    foreach ($artifact in @($exePath, $zipPath)) {
        $h = (Get-FileHash -LiteralPath $artifact -Algorithm SHA256).Hash.ToLowerInvariant()
        $checksums.Add("$h  $([System.IO.Path]::GetFileName($artifact))")
    }
    $sumPath = Join-Path $distDir 'SHA256SUMS.txt'
    [System.IO.File]::WriteAllText($sumPath, (($checksums -join "`r`n") + "`r`n"), [System.Text.UTF8Encoding]::new($false))

    Write-Host "Build complete:" -ForegroundColor Green
    Get-ChildItem -LiteralPath $distDir -File | Select-Object Name, @{n='KB';e={[math]::Round($_.Length/1KB,1)}} | Format-Table -AutoSize
    Get-Content -LiteralPath $sumPath
} finally {
    if (Test-Path -LiteralPath $stageDir) { Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue }
}
