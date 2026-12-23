# C2Cleaning — 轻量化 Windows C 盘清理与可视化工具

零依赖、纯 PowerShell 5.1 + 原生 HTML/CSS/SVG/JS（基于 `.NET TcpListener`，无需 Node.js、Python 或 `http.sys`）的 Windows C 盘缓存清理小工具。支持 **离线快照仪表盘**、**本地交互控制台（蓝 / 紫 / 绿主题与浅色/深色模式）**、**清理前路径清单确认** 以及 **可选的 Windows 计划任务周期清理**。

> [!CAUTION]
> **重要风险提示与备份声明**
>
> 1. **操作前请务必自行备份重要数据！** 在首次运行清理或启用自动周期任务前，请备份个人文档、桌面文件、下载内容、项目代码、剪辑工程草稿、聊天记录及未保存的工作文件；如计划执行管理员/系统级清理或 DISM 清理，强烈建议先在 Windows 中创建一次**系统还原点**。
> 2. **存在数据丢失与系统回滚受限风险**：尽管脚本采用白名单子目录策略，但任何自动化删除工具在软件目录结构变化、路径异常、或存在未预期用户数据时都可能造成误删；清理应用缓存/沙箱可能导致部分软件需要重新登录、重新下载运行组件或短暂启动变慢；执行 `DISM /StartComponentCleanup /ResetBase` 会**永久移除已安装 Windows 更新的卸载/回滚能力**。
> 3. **责任自负**：本仓库按“原样”（AS IS）提供，不作任何担保。请务必先使用只读的 **`DryRun` 预览扫描** 核对每一条待清理路径，确认无误后再执行清理。

---

## 一、环境要求

- **操作系统**：Windows 10 / Windows 11
- **运行环境**：系统自带 Windows PowerShell 5.1（无需安装任何第三方依赖）
- **浏览器**：Edge / Chrome 等任意现代浏览器（仅本地访问 `127.0.0.1`，100% 离线可用）
- **权限**：
  - 打开仪表盘 / 预览扫描 / 用户侧清理：**普通用户权限**（无需管理员）
  - 系统侧缓存清理 / DISM 组件库清理 / 注册或卸载计划任务：**管理员权限（UAC）**

---

## 二、从零开始使用（新用户必读）

### 第 1 步：获取项目到固定目录

使用 Git 克隆（或在 GitHub 页面下载 ZIP 解压）到一个**长期不移动的文件夹**，例如 `D:\Tools\C2Cleaning` 或 `E:\C_Cleaning`：

```powershell
git clone https://github.com/Can-Guo/C2Cleaning.git
cd C2Cleaning
```

> 提示：如果后续计划启用 Windows 计划任务，请勿在注册后随意移动该文件夹；若移动了位置，需重新运行「保存并同步计划任务」更新脚本路径。

### 第 2 步：退出占用缓存的常用软件（推荐）

清理前建议关闭浏览器（Edge / Chrome）、剪辑软件、飞书、豆包、微信/企业微信、VS Code / Cursor 及软件更新器，避免文件被占用导致无法释放，或清理过程中缓存被立刻重写。

### 第 3 步：启动可视化控制台并先做「预览扫描」

双击目录中的 **`打开可视化控制台.cmd`**（不会弹出 UAC，也不会后台常驻；关闭窗口或点击网页右上角 `⏻` 即可退出）：

1. 网页会自动在默认浏览器打开（`http://127.0.0.1:<端口>/?token=...`）。
2. **先点击「预览扫描」（DryRun）**，此操作完全只读、不删除任何文件。
3. 切换到 **「待清理清单」** 标签页，逐条检查即将清理的文件夹、文件、处理方式与预估大小。

### 第 4 步：按需自定义配置（推荐）

在网页 **「周期与配置」** 标签页修改并保存，或直接编辑根目录下的 `config.json`：

- **用户侧清理分类开关**（14 类）：可单独关闭不想清理的软件（例如保留 `pkg` 包管理器缓存、保留 `edge`/`chrome` 浏览器缓存或特定办公软件沙箱）。
- **永久保护路径 `protectPaths`**：填写关键字（每行一个，如 `Doubao`、`pnpm\store`），路径命中任意关键字的项将被永久跳过。
- **告警与节流阈值**：
  - `warnFreeGB`（默认 `12`）：低于此值显示告警
  - `cautionFreeGB`（默认 `20`）：低于此值显示注意状态
  - `dismThresholdGB`（默认 `20`）：完整清理时可用空间低于此值会触发 DISM
  - `dismEveryDays`（默认 `90`）：距上次 DISM 达到此天数会触发 DISM
  - `minCleanSizeMB`（默认 `5`）：忽略小于此阈值的目录
  - `logMaxKB`（默认 `300`）：日志自动轮转上限

> 注意：克隆后首次使用前，`config.json` 中的 `categories` 默认全部开启；请根据本机已安装软件与个人习惯先审阅再清理。

### 第 5 步：确认清单后执行首次清理

- 点击 **「用户侧清理」** 或 **「完整清理 (UAC)」** 时，控制台会先自动执行一次最新 `DryRun`，再弹出确认窗逐条列出即将删除的路径与预估释放量。
- 核对无误后再点击 **「确认执行清理」**。

### 第 6 步（可选）：开启周期性自动清理

**只有当你已完成第 3–5 步并确认清理列表符合预期后**，再考虑启用自动任务：

1. 在网页 **「周期与配置」** 中设置：自动运行开关（启用/暂停）、执行频率（每周 / 每天）、星期、执行时间（默认每周日 `20:00`）。
2. 点击 **「保存并同步计划任务 (UAC)」**，在弹出的 Windows UAC 窗口点「是」。
3. 注册完成后，即使关闭控制台和浏览器，Windows 任务计划程序也会在设定时间静默执行（运行前需电脑开机且已登录当前账户；错过时间则在下次开机登录后自动补跑）。
4. 如需随时停用或卸载：在网页将开关改为「暂停」并同步，或直接点击 **「卸载计划任务」**。

---

## 三、权限等级、风险分级与不同使用方式

请根据自身需求与风险承受能力选择对应模式：

| 等级 | 能力 / 模式 | 所需权限 | 风险等级 | 实际操作范围 | 适用场景与警告 |
|---|---|---|---|---|---|
| **L0** | **预览扫描（DryRun）** | 普通用户 | **无风险** | 仅只读统计并输出待清理清单（`last-dryrun.json`），不删除任何文件 | 每次清理前、修改 `config.json` 后**必做** |
| **L1** | **仅用户侧清理** | 普通用户（免 UAC） | **低风险** | 清空 `AppData\Local` / `Roaming` 中白名单缓存、日志、崩溃转储、旧安装包、各 `*_updater` 更新器内容、UWP `LocalCache/TempState`、当前用户回收站 | 日常安全释放空间；**注意**：清空回收站不可撤销，部分应用缓存重建期间加载会变慢 |
| **L2** | **系统侧缓存清理（跳过 DISM）** | 管理员（UAC） | **中等风险** | 在 L1 基础上清空 `SoftwareDistribution\Download`（会临时启停 `wuauserv`/`bits`）、`Panther`、`Windows\Logs`、`Windows\Temp`、`WER`、`LiveKernelReports`、`Minidump`、所有 SID 回收站、升级残留目录（`$WINDOWS.~BT`、`$WinREAgent`、`Windows.old` 等）、传递优化缓存 | 磁盘紧张或系统大更新后使用；**警告**：会删除 `Windows.old` 等升级回滚残留与系统升级诊断日志，操作前确认系统运行正常且无需回退 |
| **L3** | **完整清理（含 DISM `/ResetBase`）** | 管理员（UAC） | **较高风险** | 在 L2 基础上执行 `dism.exe /Online /Cleanup-Image /StartComponentCleanup /ResetBase`（耗时约 10–30 分钟，期间请勿关窗或强制断电） | 长期未清理 WinSxS 且空间紧缺时；**警告**：`/ResetBase` 会**永久移除已安装更新的卸载/回滚能力**，务必先确认当前系统稳定并已备份重要数据 |
| **L4** | **周期性自动清理（计划任务）** | 注册时 UAC，运行时静默最高权限 | **中高风险（无人值守）** | 按计划自动执行 L1 + L2，并在「可用空间 < `dismThresholdGB`」或「距上次 DISM ≥ `dismEveryDays` 天」时自动升级为 L3（DISM） | 长期维护使用；**警告**：后台静默自动删除无法每次人工弹窗确认，**必须**在确认白名单、`protectPaths` 与阈值合理后再开启；若不希望自动执行 DISM，可将 `dismThresholdGB` 设为 `1`、`dismEveryDays` 设为 `365` 或手动修改脚本加上 `-SkipDism` |

### 命令行进阶用法（按需选择）

如果不使用网页控制台，也可以直接在 PowerShell 中按风险等级调用脚本：

```powershell
# L0：只读预览扫描（普通权限，安全）
powershell -NoProfile -ExecutionPolicy Bypass -File .\cleanup-C-user.ps1 -DryRun

# L1：仅用户侧清理（普通权限，免 UAC）
powershell -NoProfile -ExecutionPolicy Bypass -File .\cleanup-periodic.ps1 -UserOnly

# L2：系统侧缓存清理，明确跳过 DISM 和/或保留 Windows 更新缓存（管理员 PowerShell）
powershell -NoProfile -ExecutionPolicy Bypass -File .\cleanup-C-elevated-v2.ps1 -SkipDism
powershell -NoProfile -ExecutionPolicy Bypass -File .\cleanup-C-elevated-v2.ps1 -SkipDism -KeepWinUpdateCache

# L3：完整清理并强制执行 DISM（管理员 PowerShell，高风险，请先备份）
powershell -NoProfile -ExecutionPolicy Bypass -File .\cleanup-periodic.ps1 -ForceDism

# L4：注册 / 修改 / 暂停 / 卸载计划任务（管理员 PowerShell）
powershell -NoProfile -ExecutionPolicy Bypass -File .\install-cleanup-tasks.ps1 -Frequency Weekly -DayOfWeek Sunday -At "20:00"
powershell -NoProfile -ExecutionPolicy Bypass -File .\install-cleanup-tasks.ps1 -Frequency Daily -At "21:30"
powershell -NoProfile -ExecutionPolicy Bypass -File .\install-cleanup-tasks.ps1 -Disabled
powershell -NoProfile -ExecutionPolicy Bypass -File .\install-cleanup-tasks.ps1 -Uninstall
```

也可以双击 **`启动C盘清理.cmd`** 使用简洁的命令行菜单，或双击 **`dashboard.html`** 直接浏览最近一次生成的离线快照（不启动任何服务）。

---

## 四、默认不会触碰的目录

为降低风险，脚本不会主动清理以下位置：
- 个人目录：`Documents`（文档）、`Desktop`（桌面）、`Downloads`（下载）、`Pictures`、`Videos`、`Music`
- 云盘占位目录（如 OneDrive 同步目录）
- 已安装程序目录（`Program Files`、`Program Files (x86)`、`AppData\Local\Programs`）
- 聊天记录数据库、浏览器书签/密码/历史/Cookie、编辑器 `User` 配置
- 系统核心目录（`System32`、`C:\Windows\Installer`、Defender 等）

> 再次提醒：**软件更新器或第三方应用可能自定义数据目录**，因此请务必通过 `DryRun` 与 `protectPaths` 核实后再运行真实清理。

---

## 五、文件说明

| 文件 | 说明 |
|---|---|
| `打开可视化控制台.cmd` / `start-ui.ps1` | 启动本地 HTML 交互控制台（仅监听 `127.0.0.1`，一次性令牌校验 POST 操作，关闭窗口即退出） |
| `dashboard.html` | 零依赖离线/在线双模 UI（支持蓝/紫/绿主题色、浅色/深色模式、趋势图、清理前清单确认弹窗） |
| `build-dashboard.ps1` | 收集实时磁盘/任务/日志与系统侧只读预览，生成 `dashboard-data.js` |
| `启动C盘清理.cmd` / `start-cleanup.ps1` | 命令行交互菜单入口 |
| `config.json` | 统一配置文件（任务周期、阈值、分类开关、保护路径、主题偏好） |
| `cleanup-periodic.ps1` | 调度脚本（用户侧 → 系统侧/按需 DISM → 刷新仪表盘快照） |
| `cleanup-C-user.ps1` | 用户侧白名单缓存清理（支持 `-DryRun`） |
| `cleanup-C-elevated-v2.ps1` | 系统侧提权清理（支持 `-SkipDism` / `-KeepWinUpdateCache`，自动轮转日志并过滤 DISM 进度条） |
| `install-cleanup-tasks.ps1` | 注册、修改、暂停或卸载 Windows 计划任务 |

运行时生成的 `dashboard-data.js`、`last-dryrun.json`、`last-user-run.json`、`dism-last-date.txt` 及所有 `*-log*.txt` 日志均已被 `.gitignore` 排除，不会提交到 Git 仓库。

---

## 六、卸载方式

1. 若曾启用自动清理，先在网页点击 **「卸载计划任务」**（或管理员 PowerShell 执行 `install-cleanup-tasks.ps1 -Uninstall`）。
2. 确认控制台窗口已关闭。
3. 直接删除项目文件夹即可，无注册表或常驻服务残留。
