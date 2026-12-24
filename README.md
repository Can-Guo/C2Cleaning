# C2Cleaning — 轻量化 Windows C 盘清理与可视化工具

零依赖、纯 PowerShell 5.1 + 原生 HTML/CSS/SVG/JS（基于 `.NET TcpListener`，无需 Node.js、Python 或 `http.sys`）的 Windows C 盘缓存清理小工具。采用简洁克制的 Apple 风格界面，支持 **插件化规则库**、**风险分级与占用进程提示**、**清理前逐条勾选确认弹窗**、**本周膨胀归因榜（Growth Diff）**、**只读大文件雷达（识别 OneDrive 云占位）**、**低空间 Toast 提醒** 以及 **可选的 Windows 计划任务周期清理**。

> [!CAUTION]
> **重要风险提示与备份声明**
>
> 1. **操作前请务必自行备份重要数据！** 在首次运行清理或启用自动周期任务前，请备份个人文档、桌面文件、下载内容、项目代码、剪辑工程草稿、聊天记录及未保存的工作文件；如计划执行管理员/系统级清理或 DISM 清理，强烈建议先在 Windows 中创建一次**系统还原点**。
> 2. **存在数据丢失与系统回滚受限风险**：尽管脚本采用白名单子目录策略，但任何自动化删除工具在软件目录结构变化、路径异常、或存在未预期用户数据时都可能造成误删；清理应用缓存/沙箱可能导致部分软件需要重新登录、重新下载运行组件或短暂启动变慢；执行 `DISM /StartComponentCleanup /ResetBase` 会**永久移除已安装 Windows 更新的卸载/回滚能力**。
> 3. **责任自负**：本仓库按“原样”（AS IS）提供，不作任何担保。请务必先使用只读的 **`DryRun` 预览扫描** 核对每一条待清理路径，确认无误后再执行清理。

---

## 一、目录结构

```text
C2Cleaning/
├── 打开可视化控制台.cmd           # 推荐入口：启动本地 HTML 交互控制台
├── 启动C盘清理.cmd               # 命令行交互菜单入口
├── LICENSE                      # MIT License（© 2026 Can-Guo）
├── config.json                  # 统一配置文件（周期、阈值、软隔离、分类开关、保护路径）
├── rules/                       # 插件化 JSON 规则库（支持社区 PR 扩展新软件）
│   ├── browsers.json            # Edge / Chrome 缓存规则
│   ├── dev-ai.json              # 临时文件 / 包管理器 / 编辑器 / 动态更新器规则
│   ├── cn-apps.json             # 常见国产办公与剪辑软件缓存规则
│   └── system.json              # Windows 系统侧清理项与风险等级定义
├── src/
│   ├── launcher/Program.cs      # 零依赖单文件 EXE 启动器源码
│   ├── ui/
│   │   ├── dashboard.html       # 零依赖 Apple 风格 HTML UI（离线/在线双模）
│   │   └── dashboard-data.js    # 运行时自动生成的数据快照（.gitignore 忽略）
│   └── core/
│       ├── cleanup-user.ps1     # L1 用户侧规则驱动清理（含占用进程检测与膨胀快照）
│       ├── cleanup-system.ps1   # L2/L3 系统侧提权清理（WU/Panther/回收站/DISM）
│       ├── cleanup-periodic.ps1 # 调度入口（用户侧 → 系统侧 → 低空间 Toast → 刷新仪表盘）
│       ├── scan-radar.ps1       # 只读大文件雷达（跳过联接，区分 OneDrive 云占位）
│       ├── scan-leftovers.ps1   # 卸载残留雷达（孤儿目录置信度评估 + 三模式清理）
│       ├── organize-files.ps1   # 「归位」桌面与下载整理助手（可撤销整理 + 三模式清理）
│       ├── restore-point.ps1    # 「后悔药」系统还原点管理（仅管理 [C2Cleaning] 标记）
│       ├── scan-migration.ps1   # 只读治本迁移体检（hiberfil/pagefile/AI缓存/WSL）
│       ├── quarantine.ps1       # 7 天软隔离可逆恢复与过期清理
│       └── build-dashboard.ps1  # 汇总状态、Growth Diff、隔离区与迁移体检
├── scripts/
│   ├── start-ui.ps1             # 本地 TcpListener Web 服务（仅 127.0.0.1 + 随机令牌）
│   ├── start-cleanup.ps1        # 命令行菜单逻辑
│   ├── install-task.ps1         # 注册/更新/暂停/卸载 Windows 计划任务
│   └── build-exe.ps1            # 一键构建单文件 EXE、ZIP 与 SHA256SUMS
├── .github/workflows/
│   └── release.yml              # 推送 v* 标签自动测试、构建 EXE 并发布 GitHub Release
├── tests/
│   └── verify.ps1               # 自动化自检脚本（AST、BOM、规则库、DryRun、JS、HTTP+CSRF）
├── logs/                        # 运行日志（自动生成与轮转，.gitignore 忽略）
└── history/                     # DISM 日期、膨胀快照与雷达结果（.gitignore 忽略）
```

---

## 二、环境要求

- **操作系统**：Windows 10 / Windows 11
- **运行环境**：系统自带 Windows PowerShell 5.1（无需安装任何第三方依赖）
- **浏览器**：Edge / Chrome 等现代浏览器（100% 离线可用，无外部 CDN）
- **权限**：
  - 打开仪表盘 / 预览扫描 / 大文件雷达 / 用户侧清理：**普通用户权限**（免 UAC）
  - 系统侧缓存清理 / DISM 组件库清理 / 注册或卸载计划任务：**管理员权限（UAC）**

---

## 三、从零开始使用（新用户必读）

### 第 1 步：获取项目到固定目录

```powershell
git clone https://github.com/Can-Guo/C2Cleaning.git
cd C2Cleaning
```

> 也可直接从 GitHub Release 下载单文件 **`C2Cleaning-v2.3.0-win-x64.exe`** 双击运行（自动解压至 `%LOCALAPPDATA%\C2Cleaning`，升级时会保留你的 `config.json`、`logs/`、`history/`）。如启用计划任务，请勿在注册后随意移动文件夹。

### 第 2 步：关闭占用缓存的软件（推荐）

清理前建议退出浏览器（Edge / Chrome）、剪辑软件、飞书、豆包、微信/企业微信、VS Code / Cursor 及软件更新器，避免文件被锁住或立即重写。

### 第 3 步：启动控制台并运行预览扫描（DryRun）

双击根目录 **`打开可视化控制台.cmd`**（不弹 UAC，关闭窗口或点击网页右上角 `⏻` 即退出，无后台常驻），然后点击 **「预览扫描」** 核对所有即将清理的具体路径。

### 第 4 步：按需调整配置

在网页 **「周期与配置」** 中修改分类开关、保护路径、告警线和 DISM 节流周期（也可直接编辑 `config.json`）。

### 第 5 步：确认清单并按需勾选后执行清理

点击 **「用户侧清理」** 或 **「完整清理 (UAC)」**，控制台会先刷新最新清单并弹出确认窗：每一行最右侧均提供复选框（默认全选，**取消勾选仅跳过本次清理，不修改 `config.json`**），核对无误后再点击 **「确认执行清理」**。

### 第 6 步（可选）：开启周期性自动清理

确认白名单与 `protectPaths` 符合预期后，在「周期与配置」设置频率/星期/时间，点击 **「保存并同步计划任务 (UAC)」**（或直接切换顶部卡片的 **「自动清理」** 快捷开关）。若清理结束后 C 盘仍低于 `warnFreeGB`，将自动弹出原生 Windows Toast 低空间告警通知。

---

## 四、UI 功能与操作指南（v2.3.0）

```mermaid
flowchart LR
    A["双击 打开可视化控制台.cmd 或 EXE"] --> B["总览：磁盘环形图 / 趋势 / 膨胀归因榜"]
    B --> C["预览扫描 (DryRun，只读)"]
    C --> D["待清理清单：风险徽章 / 进程提示 / 仅看>0"]
    D --> E{"选择清理级别"}
    E -->|免 UAC| F["用户侧清理 → 右侧复选框勾选 → 执行"]
    E -->|需 UAC| G["完整清理 → 右侧复选框勾选 → UAC 执行"]
    B --> R["大文件雷达：只读 Top 大文件/目录（识别云占位）"]
    B --> H["周期与配置：计划参数 / 分类预设 / 保护路径"]
    H --> I["保存并同步计划任务 (UAC)"]
```

### 1. 顶部磨砂导航栏与双模式（v2.2.0 Liquid Glass 主题）
- 全新 **Apple Liquid Glass / macOS Sequoia** 风格界面：浅色「宣纸瓷感白玻璃」与深色「曜石钛金毛玻璃」双主题，支持顶光氛围随紫 / 蓝 / 绿主题色联动变化。
- 左侧显示 `C2Cleaning`、版本号徽章（**`v2.3.0`**）与运行模式徽章：`本地控制台`（交互模式）或 `静态快照`（双击 `src/ui/dashboard.html` 只读查看）。
- **`简约模式 | 专家模式` 切换开关**（默认 **`简约模式`**，选择自动记忆在 `localStorage`）：
  - **简约模式**：仅展示标题栏 + 两个核心卡片（磁盘空间 / 周期维护状态）+ 底部极简健康简报条（以 **`你的C盘状态：`** 开头，提示预计还能撑约多少天、最大膨胀元凶、安全清理可释放量），右侧配 **`专家模式 · 10 页 ›`** 胶囊按钮一键展开完整工具。
  - **专家模式**：显示完整 **10 个分段胶囊标签页**：**`总览`** / **`待清理清单`** / **`大文件雷达`** / **`卸载残留`** / **`桌面整理`** / **`历史记录`** / **`周期与配置`** / **`运行日志`** / **`文档指南`** / **`版本历史`**。
- 右侧 **紫 / 蓝 / 绿** 主题色圆点一键换肤；**`EN` / `中`** 按钮一键切换中英文界面（默认中文，自动记忆）；`↻` 刷新状态、`◐` 切换浅色/深色、`⏻` 安全关闭本地服务。

### 2. 总览页
- **磁盘空间卡片**：环形图直观呈现可用容量与健康状态；底部 4 个等高操作按钮按色系清晰分组——**扫描组（主题色系：`增量扫描` / `重新扫描`）** 与 **清理组（暖色警示系：`用户侧清理` / `完整清理 (UAC)`）**，并实时展示 **增量极速扫描耗时对比与缓存命中数**（`history/scan-cache.json`）。
- **周期维护状态卡片**：右上角内置 **「自动清理」快捷开关**（一键启用/暂停计划任务并触发 UAC 同步）；4 张小卡显示任务状态、DISM 节流倒计时、上次释放量及最近预览预估。
- **可用空间趋势 & 释放构成**：悬停趋势节点查看历次可用空间与耗时；右侧按分类展示预估或实际释放占比。
- **膨胀归因榜（Growth Diff，v1.4.0 新增）**：每次扫描或清理时自动写入轻量快照 `history/growth-snapshots.json`（最多保留 14 份），对比近 7 天变化，直接列出是哪些目录在悄悄涨空间（红字 `+` 表示膨胀，绿字 `-` 表示缩减）。

### 3. 待清理清单页
- 按 **关键字**、**分类**、**范围**（`全部` / `仅用户侧` / `仅系统侧` / `上次清理记录`）与 **风险等级**（`可自动重建` / `低风险` / `注意` / `高风险`）实时筛选。
- **「仅看 >0」开关**：一键隐藏 `0 MB` 或跳过项。
- **运行中占用进程提示**：若规则对应的软件正在运行（如 `msedge`、`Weixin`、`Feishu`、`Code`），页内会提示建议先关闭后再清理，实际清理跳过时日志也会标明原因。

### 4. 大文件雷达 / 卸载残留 / 桌面整理（v2.3.0 全新拆分）
- **大文件雷达**：扫描用户目录并标注 OneDrive 云端占位文件（`云占位·非物理`）；Top 大文件支持复选框与统一的 **3 选 1 处理方式**（**`永久清除（默认 · 警告无后悔药）`** / **`移入软隔离（非 C 盘 · 可恢复）`** / **`移至回收站（可还原）`**），底部附只读 **「治本迁移体检」**（检测 `hiberfil.sys`、`pagefile.sys`、`uv/pip/npm/HF/Ollama` 与 WSL `.vhdx`）。
- **卸载残留（独立标签页）**：只读扫描 `AppData\Local / Roaming / LocalLow`，交叉比对注册表已安装列表与当前运行进程，给出 **高 / 中 / 低** 置信度与判断依据（默认仅勾选高置信度项），采用统一的 3 选 1 处理方式且绝不触碰仍在使用的软件。
- **桌面整理（独立标签页）**：严格仅扫描 `Downloads` 与 `Desktop` 两个目录，按安装包 / 压缩包 / 图片 / 文档 / 视频 / 音频 / 项目代码 / 大文件 / 长期未动 / 重复分组；支持一键整理至 **系统自带用户目录（图片 / 文档 / 视频 / 音乐…）**、**桌面分类目录（`Desktop\Pictures / Project / Video / Application / Documents…`）** 或 **非 C 盘归档目录**，生成 **可撤销整理清单**（`history/organizer-batches.json`），同时支持勾选后统一的 3 选 1 一键清理。

### 5. 清理前确认弹窗（逐条勾选跳过 + 7 天软隔离）
- 点击「用户侧清理」或「完整清理 (UAC)」时自动刷新最新预览，并按用户侧 / 系统侧分区列出每条路径、风险徽章、处理方式与大小。
- **最右侧复选框（默认全选）**：取消勾选即可跳过本次清理，**不修改 `config.json`**；在完整清理中取消勾选「回收站」，用户侧与系统侧会同步跳过。
- **软隔离（可逆）开关（v2.0.0 新增）**：弹窗底部可一键勾选本次是否先将用户侧目录移入软隔离区（优先非 C 盘 `C2Cleaning_Quarantine`，否则 `history\quarantine`），默认保留 **7 天**，可在 **「历史记录」** 页一键 **「恢复」** 或 **「清空」**。
- 每个分区表头支持 **全选 / 全不选 / 半选**；右上角 `已选 X / Y` 与底部预估释放量实时联动重算；选为 `0` 项时自动禁用确认按钮。

### 6. 周期与配置 / 历史记录 / 运行日志 / 文档指南 / 版本历史
- **周期与配置**：左侧显示系统实际注册的任务状态；右侧可修改启用/暂停、每周/每天、星期、时间，点击 **「保存并同步计划任务 (UAC)」** 即可同步。用户侧清理分类改为 **按本机 C 盘实际状态动态探测**（未安装的软件自动折叠至「未在本机检测到的分类」），支持 **「全选」 / 「仅推荐安全项」 / 「全不选」** 预设按钮、实时联动的 **「已开启分类的本地路径」** 展开/折叠清单（支持一键定位目录），以及 **「自定义清理目录（`rules/custom.json`）」** 增删管理（仅允许 C 盘路径并拦截系统根目录）。下方支持配置阈值、日志轮转、**默认软隔离与保留天数、自定义软隔离目录（仅限非 C 盘，支持一键选择盘符）** 及 `protectPaths`。
- **历史记录**：展示每次周期清理的起始/结束空间、净增、DISM 状态与耗时，下方附带 **「软隔离区（7 天可逆恢复）」** 与 **「后悔药」系统还原点**（**L3 含 DISM /ResetBase 强制创建还原点，失败硬终止不允许跳过；L2 默认创建，失败可确认后跳过；L1 无需还原点**，到期仅清除 `[C2Cleaning]` 标记还原点）。
- **运行日志**：可切换查看 3 份运行日志，内置 **「自动滚到底部」** 开关与 **「复制日志」** 按钮。
- **文档指南**：内置零依赖 Markdown 渲染器实时预览 `README.md`（支持 **「刷新文档」** 与 **「查看源码 / 预览排版」**），页面顶部与两行页脚集中展示 **版本号（`v2.3.0`）、MIT License、GitHub 链接与 `© 2026 Can-Guo` 版权信息**。
- **版本历史（v2.2.0 新增）**：位于「文档指南」最右侧，离线读取 `CHANGELOG.json`，按 **最新 → 初始** 时间线展示每个版本的中英文更新清单。

---

## 五、权限等级、风险分级与命令行用法

| 等级 | 模式 | 所需权限 | 风险等级 | 实际操作范围与警告 |
|---|---|---|---|---|
| **L0** | **预览扫描 / 大文件雷达** | 普通用户 | **无风险** | 仅只读统计并生成 `history/last-dryrun.json` 或 `last-radar.json`，不删除任何文件 |
| **L1** | **仅用户侧清理** | 普通用户（免 UAC） | **低风险** | 按 `rules/*.json` 清空 `AppData` 白名单缓存、日志、崩溃转储、`*_updater` 更新器内容、UWP 缓存与当前用户回收站；回收站清空不可撤销 |
| **L2** | **系统侧缓存清理（跳过 DISM）** | 管理员（UAC） | **中等风险** | 在 L1 基础上清空 `SoftwareDistribution\Download`、`Panther`、`Logs`、`Temp`、`WER`、`Minidump`、全 SID 回收站、升级残留（如 `Windows.old`）与传递优化缓存 |
| **L3** | **完整清理（含 DISM `/ResetBase`）** | 管理员（UAC） | **较高风险** | 在 L2 基础上执行 `dism.exe /Online /Cleanup-Image /StartComponentCleanup /ResetBase`（耗时 10–30 分钟）；**会永久移除已安装 Windows 更新的卸载/回滚能力** |
| **L4** | **周期性自动清理（计划任务）** | 注册时 UAC，运行时静默最高权限 | **中高风险（无人值守）** | 按计划自动执行 L1+L2，满足条件时执行 L3，低于告警线自动弹出 Windows Toast 提醒 |

```powershell
# L0：只读预览扫描 / 只读大文件雷达
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-user.ps1 -DryRun
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\scan-radar.ps1

# L1：仅用户侧清理
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-periodic.ps1 -UserOnly

# L2：系统侧缓存清理（跳过 DISM / 可选保留 Windows 更新缓存）
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-system.ps1 -SkipDism
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-system.ps1 -SkipDism -KeepWinUpdateCache

# L3：完整清理并强制执行 DISM（高风险，请先备份）
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-periodic.ps1 -ForceDism

# 测试低空间 Toast 提醒
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-periodic.ps1 -TestToast

# L4：注册 / 修改 / 暂停 / 卸载计划任务（管理员 PowerShell）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Frequency Weekly -DayOfWeek Sunday -At "20:00"
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Frequency Daily -At "21:30"
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Disabled
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Uninstall

# 自动化只读自检（BOM、AST、JSON、规则库、DryRun、JS、HTTP+CSRF）
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\verify.ps1
```

---

## 六、默认不会触碰的目录

- 个人目录：`Documents`（文档）、`Desktop`（桌面）、`Downloads`（下载）、`Pictures`、`Videos`、`Music`
- 云盘占位目录（如 OneDrive 同步目录）
- 已安装程序目录（`Program Files`、`Program Files (x86)`、`AppData\Local\Programs`）
- 聊天记录数据库、浏览器书签/密码/历史/Cookie、编辑器 `User` 配置
- 系统核心目录（`System32`、`C:\Windows\Installer`、Defender 等）

## 七、卸载方式

1. 若曾启用自动清理，先在网页点击 **「卸载计划任务」**（或管理员执行 `.\scripts\install-task.ps1 -Uninstall`）。
2. 若曾启用软隔离区，先在「历史记录」页恢复或清空所有隔离批次。
3. 关闭控制台窗口，直接删除项目文件夹即可，无注册表或常驻服务残留。

## 八、开源协议

本项目基于 [MIT License](LICENSE) 开源（Copyright © 2026 Can-Guo）。
