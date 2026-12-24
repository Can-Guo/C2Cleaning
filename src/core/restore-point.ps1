#requires -Version 5.1
<#
  C2Cleaning 「后悔药」系统还原点管理（仅创建/清除带 [C2Cleaning] 标记的还原点）
  绝不碰系统或用户自建的还原点。
  路径约定：位于 <repo>/src/core/restore-point.ps1
#>
[CmdletBinding()]
param(
    [ValidateSet('list','create','prune')]
    [string]$Action = 'list',
    [int]$RetentionDays = 7,
    [string]$Reason = '系统级清理前自动保护',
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
$storePath = Join-Path $historyDir 'restore-points.json'

function Load-Records {
    $list = New-Object System.Collections.Generic.List[object]
    if (Test-Path -LiteralPath $storePath) {
        try {
            $raw = [System.IO.File]::ReadAllText($storePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            foreach ($r in $raw) { if ($r -and $r.description -and ([string]$r.description).StartsWith('[C2Cleaning]')) { $list.Add($r) } }
        } catch {}
    }
    return ,$list
}

function Save-Records {
    param($List)
    $arr = New-Object System.Collections.ArrayList
    if ($null -ne $List) { foreach ($x in $List) { if ($null -ne $x) { $null = $arr.Add($x) } } }
    [System.IO.File]::WriteAllText($storePath, (ConvertTo-Json -InputObject $arr.ToArray() -Depth 5), [System.Text.UTF8Encoding]::new($false))
}

function Remove-WinRestorePointBySeq {
    param([int]$SequenceNumber)
    if ($SequenceNumber -le 0) { return $false }
    try {
        if (-not ('C2C.SrClient' -as [type])) {
            Add-Type -Namespace 'C2C' -Name 'SrClient' -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("srclient.dll", SetLastError = true)]
public static extern int SRRemoveRestorePoint(int dwRPNum);
'@ -ErrorAction Stop
        }
        $rc = [C2C.SrClient]::SRRemoveRestorePoint($SequenceNumber)
        return ($rc -eq 0)
    } catch {
        return $false
    }
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if ($Action -eq 'list') {
    $recs = Load-Records
    $now = Get-Date
    foreach ($r in $recs) {
        try {
            $exp = [datetime]::ParseExact([string]$r.expiresAt, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
            $rem = [int][math]::Ceiling(($exp - $now).TotalDays)
            $r | Add-Member -NotePropertyName remainingDays -NotePropertyValue ([math]::Max(0, $rem)) -Force
            $r | Add-Member -NotePropertyName expired -NotePropertyValue ($exp -lt $now) -Force
        } catch {}
    }
    Save-Records $recs
    if (-not $Quiet) {
        if ($recs.Count -eq 0) { Write-Host '暂无 C2Cleaning 创建的系统还原点。' }
        else { $recs | ForEach-Object { Write-Host ("#{0} | {1} | 剩余 {2} 天 | {3}" -f $_.sequenceNumber, $_.createdAt, $_.remainingDays, $_.description) } }
    }
    exit 0
}

if ($Action -eq 'create') {
    if (-not $isAdmin) {
        if (-not $Quiet) { Write-Host '[ERROR] 创建系统还原点需要管理员权限 (UAC)。' -ForegroundColor Red }
        exit 2
    }
    $desc = "[C2Cleaning] $(Get-Date -Format 'yyyy-MM-dd HH:mm') $Reason"
    try {
        # 确保系统盘保护已启用并创建还原点
        Checkpoint-Computer -Description $desc -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        Start-Sleep -Milliseconds 400
        $seq = 0
        try {
            $rp = Get-ComputerRestorePoint -ErrorAction SilentlyContinue |
                Where-Object { $_.Description -and ([string]$_.Description).StartsWith('[C2Cleaning]') } |
                Sort-Object -Property SequenceNumber -Descending |
                Select-Object -First 1
            if ($rp) { $seq = [int]$rp.SequenceNumber }
        } catch {}
        $now = Get-Date
        $exp = $now.AddDays([math]::Max(1, $RetentionDays))
        $recs = Load-Records
        $recs.Add([pscustomobject]@{
            id             = 'rp-' + $now.ToString('yyyyMMdd-HHmmss')
            sequenceNumber = $seq
            description    = $desc
            createdAt      = $now.ToString('yyyy-MM-dd HH:mm:ss')
            expiresAt      = $exp.ToString('yyyy-MM-dd HH:mm:ss')
            retentionDays  = [math]::Max(1, $RetentionDays)
            remainingDays  = [math]::Max(1, $RetentionDays)
            expired        = $false
        })
        Save-Records $recs
        if (-not $Quiet) {
            Write-Host ("[OK] 已创建系统还原点 #{0}：{1}（保留 {2} 天）" -f $seq, $desc, $RetentionDays) -ForegroundColor Green
        }
        exit 0
    } catch {
        if (-not $Quiet) {
            Write-Host ("[ERROR] 系统还原点创建失败：{0}" -f $_.Exception.Message) -ForegroundColor Red
        }
        exit 2
    }
}

if ($Action -eq 'prune') {
    $recs = Load-Records
    $now = Get-Date
    $kept = New-Object System.Collections.Generic.List[object]
    $pruned = 0
    foreach ($r in $recs) {
        $isExp = $false
        try {
            $exp = [datetime]::ParseExact([string]$r.expiresAt, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
            if ($exp -lt $now) { $isExp = $true }
        } catch {}
        # 严格双重校验：仅清除带 [C2Cleaning] 标记的本工具还原点
        if ($isExp -and ([string]$r.description).StartsWith('[C2Cleaning]')) {
            if ($isAdmin -and [int]$r.sequenceNumber -gt 0) {
                $null = Remove-WinRestorePointBySeq -SequenceNumber ([int]$r.sequenceNumber)
            }
            $pruned++
        } else {
            $kept.Add($r)
        }
    }
    Save-Records $kept
    if (-not $Quiet) {
        Write-Host ("已清理 {0} 个过期的 [C2Cleaning] 还原点（未触碰任何系统或用户自建还原点）。" -f $pruned) -ForegroundColor Green
    }
    exit 0
}
