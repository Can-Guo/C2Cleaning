<div align="center">

# C2Cleaning

**Lightweight · Zero-Dependency · Reversible Windows C: Drive Cleanup & Organizer**

Pure PowerShell 5.1 + Native HTML/CSS/SVG/JS (No Node.js, Python, or External CDN)

[🇨🇳 简体中文](README.md) · **🇺🇸 English**

[![Version](https://img.shields.io/badge/version-v2.3.2-blue)](CHANGELOG.json)
[![Platform](https://img.shields.io/badge/platform-Windows%2010%20%2F%2011-0078D4)](#requirements)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)

</div>

---

> [!CAUTION]
> **Backup & Risk Disclaimer — Please Read Before Use**
>
> 1. **Back up important data first**: Before running any cleanup or enabling scheduled tasks, back up your documents, desktop, downloads, code repositories, video drafts, and chat databases. Before elevated system cleanup (L2/L3), ensure Windows **System Protection (Restore Points)** is turned on.
> 2. **Irreversible operations**: Clearing app caches may require signing back into some apps or re-downloading components. **`DISM /StartComponentCleanup /ResetBase` (L3) permanently removes the ability to uninstall or roll back installed Windows Updates.**
> 3. **Scan before you clean**: This repository is provided "AS IS" without warranty. Always run read-only **`Incremental Scan` / `Full Rescan`** first and review every path before cleaning.

---

## Table of Contents

- [Highlights](#highlights)
- [Requirements](#requirements)
- [Quick Start (5 Steps)](#quick-start-5-steps)
- [UI Guide (10 Expert Tabs)](#ui-guide-10-expert-tabs)
- [Safety Nets (Restore Points & Soft Quarantine)](#safety-nets-restore-points--soft-quarantine)
- [Permission Levels & CLI Usage](#permission-levels--cli-usage)
- [Repository Layout](#repository-layout)
- [Protected Areas & Uninstall](#protected-areas--uninstall)
- [License](#license)

---

## Highlights

| Feature | Description |
| :--- | :--- |
| **Apple Liquid Glass UI** | Light porcelain glass & dark obsidian titanium glass themes, Purple/Blue/Green accents, bilingual ZH/EN toggle, `Elder Mode` / `Simple Mode` / `Expert Mode` |
| **Incremental Fast Scan** | Caches directory sizes & timestamp signatures for instant repeat scans with live duration comparison and hit counts; run **Full Rescan** anytime |
| **Pre-Clean Conflict Guard** | Detects active Windows Update, backup/restore, or disk health issues and advises deferring L2/L3 cleanup |
| **Duplicate Large File Radar** | Hashes `≥20 MB` user files (skipping cloud placeholders & `node_modules`), keeps newest copy by default with **3-mode cleanup** |
| **Space Ledger & Rebound** | Tracks estimated vs actual freed space and gap reasons; compares cleanup baseline vs latest snapshot with space-saving advice |
| **Modular Rule Packs** | External `rules/*.json` (browsers / dev & AI / CN apps / system); dynamically shows only installed categories on your PC plus custom folder rules |
| **Disk Radar & Migration Advisor** | Read-only scan highlighting OneDrive cloud placeholders; read-only check for `hiberfil.sys`, `pagefile.sys`, AI caches, and WSL `.vhdx` |
| **Leftover Radar** | Scans `AppData` against the Windows Uninstall registry & running processes, scoring **High / Medium / Low** confidence with explicit reasons |
| **Desktop & Downloads Organizer** | Scans only `Downloads` & `Desktop`; moves files into Windows user libraries, Desktop category folders, or a non-C: archive with an **undo manifest** |
| **Unified 3-Mode Disposition** | Disk Radar, Leftovers, and Organizer all support: **`Permanent Delete` (default, strong warning)** / **`Soft Quarantine` (non-C:, reversible)** / **`Recycle Bin`** |
| **Tiered Restore Points & Toast** | L3 (DISM) requires a `[C2Cleaning]` restore point before running; periodic task pops native Windows Toast alerts on low space |

---

## Requirements

- **OS**: Windows 10 / Windows 11 (built-in PowerShell 5.1, zero third-party dependencies)
- **Browser**: Edge / Chrome or any modern browser (100% offline, local `127.0.0.1` + random token)
- **Permissions**:
  - Dashboard / Scanning / Disk Radar / Leftovers / Organizer / User Cleanup: **Standard user (no UAC)**
  - System Cleanup / DISM / Restore Points / Scheduled Task sync: **Administrator (UAC)**

---

## Quick Start (5 Steps)

### 1. Get the App

```powershell
git clone https://github.com/Can-Guo/C2Cleaning.git
cd C2Cleaning
```

> Or download the single-file launcher **`C2Cleaning-v2.3.2-win-x64.exe`** from [GitHub Releases](https://github.com/Can-Guo/C2Cleaning/releases) (extracts to `%LOCALAPPDATA%\C2Cleaning` and preserves `config.json`, `logs/`, and `history/` on upgrades). Avoid moving the folder after registering a scheduled task.

### 2. Launch the Console

Double-click **`打开可视化控制台.cmd`** (no UAC prompt; close the window or click `⏻` in the top right to exit with zero background daemons).

### 3. Scan & Inspect

Click **`Incremental Scan`** (or **`Full Rescan`**) in the default **Simple Mode** view to inspect estimated savings and every matched path.

### 4. Review & Clean

Click **`User Clean`** or **`Full Clean (UAC)`**. Every row in the confirmation modal has a right-side checkbox (unchecking skips only this run without modifying `config.json`). Toggle **Quarantine (Reversible)** for extra safety.

### 5. (Optional) Schedule Automatic Cleanup

Open **Expert Mode → Schedule & Config** to configure schedule frequency/time, non-C: **Quarantine Folder**, **Archive Folder**, category toggles, and `protectPaths`, then click **Save & Sync Task (UAC)**.

---

## UI Guide (10 Expert Tabs)

Use the top segmented switcher for **`Elder Mode | Simple Mode | Expert Mode`** (Simple Mode by default, persisted in `localStorage`; grouped separately from the Purple/Blue/Green theme swatches):

- **Elder Mode**: Enlarged text, L1-only safe cleanup (L2/L3 hidden), plus one-click **Copy Safe Report** (automatically redacts username, PC name, and file paths).
- **Simple Mode**: Shows the two core bento cards (Disk Space / Scheduled Maintenance) plus a concise bottom summary bar (estimated days left, top space grower, safe-clean estimate) and an **`Expert Mode · 10 Tabs ›`** pill.
- **Expert Mode** (10 segmented tabs):

| Tab | What It Does |
| :--- | :--- |
| **Overview** | Disk ring, color-grouped action buttons (Scan vs Cleanup), free-space trend chart, breakdown bars, and **Growth Diff** attribution |
| **Manifest** | Filterable cleanup list by keyword, category, scope, and risk (`safe`/`low`/`caution`/`high`), **>0 Only** filter, and active process lock hints |
| **Disk Radar** | Top large files (flags OneDrive cloud placeholders) & folders with unified **3-mode cleanup**; read-only **Migration Advisor** at the bottom |
| **Leftovers** | Orphaned `AppData` folder detection with High/Medium/Low confidence & reasons (High checked by default) and unified **3-mode cleanup** |
| **Organizer** | Scans only `Downloads` & `Desktop`; organizes into Windows user libraries, Desktop category folders, or non-C: archive with **undo manifest** & **3-mode cleanup** |
| **History** | Periodic cleanup history, **Soft Quarantine** restore/purge, and **System Restore Points** (create / prune expired / remaining days) |
| **Schedule & Config** | Task schedule, thresholds, section-level **Quarantine Folder** & **Archive Folder** settings, dynamic category toggles + expandable local paths, **custom cleanup folders** |
| **Logs** | Switch between periodic / user / system logs with auto-scroll & copy |
| **Docs** | Offline Markdown preview of `README.md` / `README.en.md` with refresh & raw view |
| **Changelog** | Offline bilingual timeline rendered from `CHANGELOG.json` (newest → initial) |

---

## Safety Nets (Restore Points & Soft Quarantine)

### Tiered System Restore Point Policy

| Cleanup Tier | Restore Point | On Creation Failure |
| :--- | :--- | :--- |
| **L1 User Cleanup** | Not needed (Soft Quarantine covers it) | — |
| **L2 System Cleanup (Skip DISM)** | **Created by default** | Pauses and lets you decide whether to skip |
| **L3 Full Cleanup (DISM `/ResetBase`)** | **Mandatory** | **Hard-blocks (`exit 43`), no bypass allowed** |

> All restore points carry the **`[C2Cleaning]`** prefix and default to **7-day retention** (configurable). Auto-pruning removes **only `[C2Cleaning]` restore points** and never touches Windows or user-created points.

### Soft Quarantine & Organizer Undo

- **Soft Quarantine**: Auto-selects the largest ready non-C: drive (e.g., `E:\C2Cleaning_Quarantine`), or choose your own non-C: path in **Schedule & Config**. Restore or purge batches anytime under **History**.
- **Organizer Undo**: Every organize run saves a manifest (`history/organizer-batches.json`) so you can restore files back to their exact original paths in one click.

---

## Permission Levels & CLI Usage

| Level | Mode | Privilege | Risk | Summary |
| :---: | :--- | :--- | :--- | :--- |
| **L0** | Scan / Radar | Standard user | None | Read-only snapshots, deletes nothing |
| **L1** | User Cleanup | Standard user | Low | Cleans whitelisted `AppData` caches, temp files, and current user Recycle Bin |
| **L2** | System Cleanup | Admin (UAC) | Medium | Also clears WU download cache, `Panther`, `Logs`, `Temp`, `WER`, `Minidump`, etc. |
| **L3** | Full Cleanup + DISM | Admin (UAC) | High | Adds `DISM /ResetBase` (10–30 min; removes Windows Update rollback capability) |
| **L4** | Scheduled Task | Highest (silent) | Med-High | Runs unattended on schedule with low-space Toast alerts |

```powershell
# L0: Read-only incremental scan / full rescan / radars / organizer scan
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-user.ps1 -DryRun
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-user.ps1 -DryRun -FullScan
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\scan-radar.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\scan-leftovers.ps1 -Action scan
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\organize-files.ps1 -Action scan

# L1 / L2 / L3: Cleanup execution
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-periodic.ps1 -UserOnly
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-system.ps1 -SkipDism
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-periodic.ps1 -ForceDism

# L4: Scheduled Task (Admin PowerShell)
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Frequency Weekly -DayOfWeek Sunday -At "20:00"
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Disabled
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Uninstall

# Toast test & automated verification suite
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-periodic.ps1 -TestToast
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\verify.ps1
```

---

## Repository Layout

```text
C2Cleaning/
├── 打开可视化控制台.cmd           # Recommended launcher for the local HTML UI
├── 启动C盘清理.cmd               # Interactive CLI menu
├── README.md / README.en.md     # Bilingual documentation (ZH / EN)
├── CHANGELOG.json               # Single-source changelog data (loaded offline by UI)
├── LICENSE                      # MIT License (© 2026 Can-Guo)
├── config.json                  # Unified config (schedule, thresholds, quarantine, restore points, categories)
├── rules/                       # Modular JSON rule packs (browsers / dev-ai / cn-apps / system)
├── src/
│   ├── launcher/Program.cs      # Zero-dependency single-file EXE launcher source
│   ├── ui/dashboard.html        # Zero-dependency Liquid Glass HTML console
│   └── core/                    # Cleanup, incremental cache, radars, organizer, quarantine, restore points
├── scripts/                     # start-ui / start-cleanup / install-task / build-exe
├── tests/verify.ps1             # 25 automated read-only checks
├── logs/                        # Rotating logs (gitignored)
└── history/                     # Snapshots, quarantine index, organizer batches, restore points (gitignored)
```

---

## Protected Areas & Uninstall

**Never touched by default**:
- Personal libraries (`Documents`, `Desktop`, `Downloads`, `Pictures`, `Videos`, `Music`) and OneDrive cloud placeholders
- Installed program folders (`Program Files`, `Program Files (x86)`, `AppData\Local\Programs`)
- Chat databases, browser bookmarks/passwords/cookies, editor `User` settings
- Core Windows directories (`System32`, `C:\Windows\Installer`, Defender, etc.)

**Uninstall**:
1. If you enabled a scheduled task, click **Remove Task** (or run `.\scripts\install-task.ps1 -Uninstall` as Admin).
2. If you used Soft Quarantine, restore or purge remaining batches under **History**.
3. Close the console window and delete the folder — zero registry leftovers or background services.

---

## License

Released under the [MIT License](LICENSE) (Copyright © 2026 Can-Guo).
