#requires -Version 5.1
<#
  C2Cleaning 自动化自检脚本（只读 / 不删除任何用户文件）
  用法：
    powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\verify.ps1
#>
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$rootDir = Split-Path -Parent $PSScriptRoot
$failed = 0

function Pass { param([string]$Msg) Write-Host "[PASS] $Msg" -ForegroundColor Green }
function Fail { param([string]$Msg) $script:failed++; Write-Host "[FAIL] $Msg" -ForegroundColor Red }

# 1. PowerShell scripts BOM & AST check
$psFiles = @(
    'src\core\cleanup-user.ps1',
    'src\core\cleanup-system.ps1',
    'src\core\cleanup-periodic.ps1',
    'src\core\scan-radar.ps1',
    'src\core\scan-dupes.ps1',
    'src\core\check-conflicts.ps1',
    'src\core\scan-migration.ps1',
    'src\core\scan-leftovers.ps1',
    'src\core\organize-files.ps1',
    'src\core\restore-point.ps1',
    'src\core\quarantine.ps1',
    'src\core\build-dashboard.ps1',
    'scripts\install-task.ps1',
    'scripts\start-cleanup.ps1',
    'scripts\start-ui.ps1',
    'tests\verify.ps1'
)
foreach ($rel in $psFiles) {
    $p = Join-Path $rootDir $rel
    if (-not (Test-Path -LiteralPath $p)) { Fail "Missing $rel"; continue }
    $bytes = [System.IO.File]::ReadAllBytes($p)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    if (-not $hasBom) { Fail "Missing UTF-8 BOM: $rel" }
    $t = $null; $e = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$t, [ref]$e)
    if ($e.Count -gt 0) { Fail "AST parse error in $rel : $($e[0].Message)" }
    else { Pass "PS1 BOM + AST OK: $rel" }
}

# 2. config.json + LICENSE check
try {
    $cfg = [System.IO.File]::ReadAllText((Join-Path $rootDir 'config.json'), [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    if ($cfg.thresholds -and $cfg.categories -and $cfg.task) { Pass 'config.json schema OK' }
    else { Fail 'config.json missing required sections' }
} catch { Fail "config.json invalid: $($_.Exception.Message)" }
if (Test-Path -LiteralPath (Join-Path $rootDir 'LICENSE')) { Pass 'LICENSE present (MIT)' } else { Fail 'Missing LICENSE file' }

# 2.5 rules/*.json rule packs check
$rulesDir = Join-Path $rootDir 'rules'
$validRisks = @('safe','low','caution','high')
$totalRules = 0
if (Test-Path -LiteralPath $rulesDir) {
    $packFiles = Get-ChildItem -LiteralPath $rulesDir -Filter '*.json' -File
    if ($packFiles.Count -eq 0) { Fail 'rules/ has no JSON packs' }
    foreach ($pf in $packFiles) {
        try {
            $pk = [System.IO.File]::ReadAllText($pf.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            $items = @()
            if ($pk.rules) { $items += @($pk.rules) }
            if ($pk.dynamicRules) { $items += @($pk.dynamicRules) }
            if ($pk.targets) { $items += @($pk.targets) }
            foreach ($it in $items) {
                if ($it.risk -and ($validRisks -notcontains [string]$it.risk)) {
                    throw "Invalid risk '$($it.risk)' on rule '$($it.id)'"
                }
                if (-not $it.label -and -not $it.labelPrefix -and -not $it.subdirs) { throw "Missing label/labelPrefix/subdirs on rule '$($it.id)'" }
            }
            $totalRules += $items.Count
            Pass ("Rule pack OK: rules\{0} ({1} entries)" -f $pf.Name, $items.Count)
        } catch { Fail "Rule pack invalid ($($pf.Name)): $($_.Exception.Message)" }
    }
} else { Fail 'Missing rules/ directory' }

# 2.6 DryRun smoke check (reads rules/*.json cleanly)
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $rootDir 'src\core\cleanup-user.ps1') -DryRun | Out-Null
if ($LASTEXITCODE -eq 0) { Pass 'cleanup-user.ps1 -DryRun with rules/*.json OK' }
else { Fail "cleanup-user.ps1 -DryRun failed (exit=$LASTEXITCODE)" }

# 3. dashboard.html zero-CDN resource + JS check (allows external <a> hyperlinks like GitHub)
$htmlPath = Join-Path $rootDir 'src\ui\dashboard.html'
$html = [System.IO.File]::ReadAllText($htmlPath, [System.Text.Encoding]::UTF8)
$extRefs = [regex]::Matches($html, '(?:<(?:script|img|iframe)\b[^>]*\bsrc|<link\b[^>]*\bhref)\s*=\s*["''](https?:|//)|@import\s').Count
if ($extRefs -eq 0) { Pass ("dashboard.html offline OK ({0:N1} KB, 0 external assets)" -f ([System.Text.Encoding]::UTF8.GetByteCount($html)/1KB)) }
else { Fail "dashboard.html has $extRefs external asset refs" }
$node = Get-Command node -ErrorAction SilentlyContinue
if ($node -and ($html -match '(?s)<script>\s*(.*?)\s*</script>')) {
    $tmp = Join-Path $env:TEMP 'c2c_verify.js'
    [System.IO.File]::WriteAllText($tmp, $matches[1], [System.Text.UTF8Encoding]::new($false))
    & $node.Source --check $tmp
    if ($LASTEXITCODE -eq 0) { Pass 'dashboard.html inline JS syntax OK' } else { Fail 'dashboard.html JS syntax error' }
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
}

# 4. build-dashboard.ps1 output check
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $rootDir 'src\core\build-dashboard.ps1') -Quiet
$dataPath = Join-Path $rootDir 'src\ui\dashboard-data.js'
if (Test-Path -LiteralPath $dataPath) {
    $js = [System.IO.File]::ReadAllText($dataPath, [System.Text.Encoding]::UTF8)
    $obj = (($js -replace '^window\.__CLEANUP_DATA__\s*=\s*', '') -replace ';\s*$', '') | ConvertFrom-Json
    if ($obj.disk -and $obj.systemTargets.Count -gt 0 -and (Get-Item $dataPath).Length -lt 200KB) {
        Pass ("dashboard-data.js OK ({0:N1} KB, free={1} GB, sysTargets={2})" -f ((Get-Item $dataPath).Length/1KB), $obj.disk.freeGB, $obj.systemTargets.Count)
    } else { Fail 'dashboard-data.js invalid or oversized' }
} else { Fail 'dashboard-data.js not generated' }

# 5. start-ui.ps1 HTTP + CSRF check
$outLog = Join-Path $env:TEMP 'c2c_ui_verify.txt'
$proc = Start-Process -FilePath powershell.exe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $rootDir 'scripts\start-ui.ps1'),'-NoBrowser','-Port','18797') -RedirectStandardOutput $outLog -PassThru -WindowStyle Hidden
$tok = ''
for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Milliseconds 250
    if (Test-Path $outLog) {
        try {
            $fs = [System.IO.File]::Open($outLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
            $txt = $sr.ReadToEnd(); $sr.Close(); $fs.Close()
            if ($txt -match 'token=([a-f0-9]+)') { $tok = $matches[1]; break }
        } catch {}
    }
}
try {
    $r1 = Invoke-WebRequest -Uri 'http://127.0.0.1:18797/' -UseBasicParsing -TimeoutSec 5
    $r2 = Invoke-WebRequest -Uri 'http://127.0.0.1:18797/api/status' -UseBasicParsing -TimeoutSec 5
    $unauth = 0
    try { $null = Invoke-WebRequest -Uri 'http://127.0.0.1:18797/api/shutdown' -Method Post -UseBasicParsing -TimeoutSec 5 } catch { $unauth = [int]$_.Exception.Response.StatusCode }
    $r3 = Invoke-WebRequest -Uri 'http://127.0.0.1:18797/api/shutdown' -Method Post -Headers @{ 'X-Cleanup-Token' = $tok } -UseBasicParsing -TimeoutSec 5
    if ($r1.StatusCode -eq 200 -and $r2.StatusCode -eq 200 -and $unauth -eq 403 -and $r3.StatusCode -eq 200) {
        Pass 'start-ui.ps1 HTTP + CSRF guard OK'
    } else { Fail "Unexpected HTTP codes: /=$($r1.StatusCode) status=$($r2.StatusCode) unauth=$unauth shutdown=$($r3.StatusCode)" }
} catch { Fail "HTTP test failed: $($_.Exception.Message)" }
finally {
    Start-Sleep -Milliseconds 250
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    Remove-Item $outLog -Force -ErrorAction SilentlyContinue
}

if ($failed -gt 0) { Write-Host "`nVerification FAILED ($failed error(s))." -ForegroundColor Red; exit 1 }
Write-Host "`nAll checks PASSED." -ForegroundColor Green
exit 0
