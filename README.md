# C2Cleaning — 轻量化 Windows C 盘清理与可视化工具

零依赖、纯 PowerShell 5.1 + 原生 HTML/CSS/SVG/JS（基于 `.NET TcpListener`，无需 Node.js、Python 或 `http.sys`）的 Windows C 盘缓存清理小工具。采用简洁克制的 Apple 风格界面，支持 **蓝 / 紫 / 绿主题色与浅色/深色模式**、**清理前逐条路径确认弹窗**、**离线快照仪表盘** 以及 **可选的 Windows 计划任务周期清理**。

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
├── config.json                  # 统一配置文件（周期、阈值、分类开关、保护路径）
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
│       ├── cleanup-user.ps1     # L1 用户侧白名单缓存清理（支持 -DryRun）
│       ├── cleanup-system.ps1   # L2/L3 系统侧提权清理（WU/Panther/回收站/DISM）
│       ├── cleanup-periodic.ps1 # 调度入口（用户侧 → 系统侧 → 刷新仪表盘）
│       └── build-dashboard.ps1  # 汇总状态与系统侧只读清单，生成快照
├── scripts/
│   ├── start-ui.ps1             # 本地 TcpListener Web 服务（仅 127.0.0.1 + 随机令牌）
│   ├── start-cleanup.ps1        # 命令行菜单逻辑
│   ├── install-task.ps1         # 注册/更新/暂停/卸载 Windows 计划任务
│   └── build-exe.ps1            # 一键构建单文件 EXE、ZIP 与 SHA256SUMS
├── .github/workflows/
│   └── release.yml              # 推送 v* 标签自动测试、构建 EXE 并发布 GitHub Release
├── tests/
│   └── verify.ps1               # 自动化自检脚本（AST、BOM、JSON、JS、HTTP+CSRF）
├── docs/
│   └── images/                  # README 文档截图（5 张脱敏演示截图，含 v1.2.0 全部页面）
├── logs/                        # 运行日志（自动生成与轮转，.gitignore 忽略）
└── history/                     # DISM 日期与结构化预览/清理快照（.gitignore 忽略）
```

---

## 二、环境要求

- **操作系统**：Windows 10 / Windows 11
- **运行环境**：系统自带 Windows PowerShell 5.1（无需安装任何第三方依赖）
- **浏览器**：Edge / Chrome 等现代浏览器（100% 离线可用，无外部 CDN）
- **权限**：
  - 打开仪表盘 / 预览扫描 / 用户侧清理：**普通用户权限**（免 UAC）
  - 系统侧缓存清理 / DISM 组件库清理 / 注册或卸载计划任务：**管理员权限（UAC）**

---

## 三、从零开始使用（新用户必读）

### 第 1 步：克隆到固定目录

```powershell
git clone https://github.com/Can-Guo/C2Cleaning.git
cd C2Cleaning
```

> 建议放在一个长期不移动的目录（如 `D:\Tools\C2Cleaning` 或 `E:\C_Cleaning`）。若启用计划任务后又移动了目录，需重新点击「保存并同步计划任务 (UAC)」更新脚本路径。

### 第 2 步：关闭占用缓存的软件（推荐）

清理前建议退出浏览器（Edge / Chrome）、剪辑软件、飞书、豆包、微信/企业微信、VS Code / Cursor 及软件更新器，避免文件被锁住或立即重写。

### 第 3 步：启动控制台并运行预览扫描（DryRun）

双击根目录 **`打开可视化控制台.cmd`**（不会弹 UAC，关闭窗口或点击网页右上角 `⏻` 即退出，无后台常驻），然后点击 **「预览扫描」** 核对所有即将清理的具体路径。

### 第 4 步：按需调整配置

在网页 **「周期与配置」** 中修改分类开关、保护路径、告警线和 DISM 节流周期（也可直接编辑 `config.json`）。

### 第 5 步：确认清单并按需勾选后执行清理

点击 **「用户侧清理」** 或 **「完整清理 (UAC)」**，控制台会先刷新最新清单并弹出确认窗：每一行最右侧均提供复选框（默认全选，**取消勾选仅跳过本次清理，不修改 `config.json`**），核对无误后再点击 **「确认执行清理」**。

### 第 6 步（可选）：开启周期性自动清理

确认白名单与 `protectPaths` 符合预期后，在「周期与配置」设置频率/星期/时间，点击 **「保存并同步计划任务 (UAC)」**（或直接切换顶部卡片的 **「自动清理」** 快捷开关）。

---

## 四、UI 操作指南（图文详解）

> 以下截图均使用脱敏演示数据渲染（`DEMO-PC` / `User`），实际打开时将自动展示你本机的实时状态。

```mermaid
flowchart LR
    A["双击 打开可视化控制台.cmd"] --> B["总览：查看 C 盘空间与自动任务状态"]
    B --> C["点击 预览扫描 (DryRun，只读)"]
    C --> D["待清理清单：筛选/搜索/勾选仅看>0"]
    D --> E{"选择清理级别"}
    E -->|免 UAC| F["用户侧清理 → 弹窗勾选/取消 → 执行"]
    E -->|需 UAC| G["完整清理 → 弹窗勾选/取消 → UAC 执行"]
    B --> H["周期与配置：设置计划/分类预设/保护路径"]
    H --> I["保存并同步计划任务 (UAC)"]
```

### 1. 总览页与顶部工具栏（浅色 · 蓝色主题）

![总览页（蓝色主题，浅色模式）](docs/images/ui-overview-blue.png)

- **顶部磨砂导航栏**：
  - 左侧显示 `C2Cleaning`、版本号徽章（**`v1.3.0`**）及运行模式徽章：`本地控制台`（可交互执行操作）或 `静态快照`（双击 `src/ui/dashboard.html` 直接查看，仅只读）。
  - 右侧 **紫 / 蓝 / 绿** 三个圆点：一键切换主题色。
  - `↻` 刷新实时磁盘与任务状态；`◐` 切换浅色 / 深色模式；`⏻` 安全关闭本地服务（仅控制台模式显示）。
- **页面导航栏（6 个胶囊标签页）**：`总览` / `待清理清单` / `历史记录` / `周期与配置` / `运行日志` / `文档指南`。
- **磁盘空间卡片**：环形图直观呈现可用容量与健康状态（健康 / 注意 / 告警），底部三个按钮分别对应 **「预览扫描」**、**「用户侧清理」**、**「完整清理 (UAC)」**。
- **周期维护状态卡片**：右上角新增 **「自动清理」快捷开关**，可在总览页一键启用或暂停计划任务（会提示确认并触发 UAC 同步）；下方 4 张小卡分别显示任务状态、DISM 节流倒计时、上次释放量与最近预览预估。
- **趋势图与释放构成**：悬停趋势节点可查看每次清理前后的可用空间与耗时；右侧按分类展示预估可清理或上次释放的占比条。

### 2. 待清理清单与安全筛选（深色 · 绿色主题）

![待清理清单页（绿色主题，深色模式）](docs/images/ui-manifest-dark-green.png)

- 支持按 **关键字搜索**、**分类下拉框** 与 **范围**（`全部` / `仅用户侧` / `仅系统侧` / `上次清理记录`）实时筛选。
- 新增 **「仅看 >0」快捷开关按钮**：一键过滤大小为 `0 MB` 或跳过项，只聚焦真正占用空间的条目。
- 每条记录均标明 **处理方式**（`目录内容`、`文件`、`清空内容`、`系统命令`、`本次会执行` / `本次跳过`），点击清理按钮时也会先刷新此清单并弹出确认窗供二次核对。

### 3. 清理前确认弹窗（逐条勾选跳过本次清理）

![清理前确认弹窗（右侧复选框、全选与实时重算）](docs/images/ui-confirm-checkboxes.png)

- 点击 **「用户侧清理」** 或 **「完整清理 (UAC)」** 时自动先跑一次 `DryRun`，再按 **用户侧 / 系统侧** 分区列出每条具体路径与大小。
- **右侧复选框（默认全勾选）**：取消勾选任意条目后，该行立即变淡并加删除线，**本次清理会跳过它（日志记录 `[跳过] ...（本次已取消勾选）`），不会修改 `config.json`**；在完整清理中取消勾选「回收站」，用户侧与系统侧会同步跳过。
- **表头总开关 & 实时重算**：每个分区的最右侧表头提供 **全选 / 全不选 / 半选** 复选框；右上角 `已选 X / Y` 与底部 `预计至少可释放 …` 随勾选实时更新；选为 `0` 项时「确认执行清理」按钮自动禁用。
- 系统侧被节流跳过的项（如 `本次跳过` 的 DISM）会自动灰显并禁用勾选；底部还提供 **「重新扫描」** 按钮随时刷新列表。

### 4. 周期与配置（浅色 · 紫色主题）

![周期与配置页（紫色主题，浅色模式）](docs/images/ui-schedule-purple.png)

- **系统实际注册状态 vs 修改周期参数**：左侧实时读取 Windows 任务计划程序的触发计划、权限等级、下次/上次运行时间；右侧可配置 **启用/暂停、每周/每天、星期、具体时间**，点击 **「保存并同步计划任务 (UAC)」** 即可同步到系统。
- **阈值与日志策略**：自定义告警线、注意线、DISM 触发空间阈值、DISM 节流天数、忽略小于多少 MB 的目录及日志轮转上限。
- **用户侧清理分类快捷按钮**：提供 **「全选」**、**「仅推荐安全项」**（保留豆包/飞书/微信/即梦沙箱）、**「全不选」** 三个快捷按钮，配合下方 iOS 风格开关快速定制白名单。
- **永久保护路径**：每行输入一个关键字，命中该关键字的目录或文件将被永久跳过。
- **运行日志标签页**：可切换查看 `logs/periodic-cleanup-log.txt`、`cleanup-user-log.txt`、`cleanup-system-log.txt`，内置 **「自动滚到底部」** 开关与 **「复制日志」** 按钮。

### 5. 文档指南与项目信息（浅色 · 蓝色主题）

![文档指南页（README 实时渲染、版本/GitHub/版权信息与两行页脚）](docs/images/ui-docs-blue.png)

- **实时预览 `README.md`**：内置零依赖轻量 Markdown 渲染器，支持标题、GitHub `CAUTION / WARNING / NOTE` 警示框、表格、代码块、列表与本地截图。在线控制台通过 `GET /api/readme` 与安全受限的 `GET /docs/images/<filename>` 实时读取；离线静态模式则直接读取内嵌快照与相对路径图片。
- **顶部操作按钮**：提供 **「刷新文档」** 与 **「查看源码 / 预览排版」** 切换按钮。
- **风险徽章与运行中进程提示（v1.3.0 新增）**：每条记录均显示风险等级（`可自动重建` / `低风险` / `注意` / `高风险`）并支持按风险筛选；若对应软件正在运行（如 `msedge`、`Code`、`Feishu`），页内与确认弹窗都会给出**关闭进程可释放更彻底**的提示。
- **项目信息与两行页脚**：顶部导航栏显示版本号（**`v1.3.0`**）；文档页顶部信息条与页面底部两行页脚集中展示 **版本号、GitHub 仓库链接（`github.com/Can-Guo/C2Cleaning ↗`）、`文档指南` 快捷跳转、`© 2026 Can-Guo` 版权信息** 以及备份提醒。

---

## 五、权限等级、风险分级与命令行用法

| 等级 | 模式 | 所需权限 | 风险等级 | 实际操作范围与警告 |
|---|---|---|---|---|
| **L0** | **预览扫描（DryRun）** | 普通用户 | **无风险** | 仅只读统计并生成 `history/last-dryrun.json`，不删除任何文件 |
| **L1** | **仅用户侧清理** | 普通用户（免 UAC） | **低风险** | 清空 `AppData` 白名单缓存、日志、崩溃转储、`*_updater` 更新器内容、UWP 缓存与当前用户回收站；回收站清空不可撤销 |
| **L2** | **系统侧缓存清理（跳过 DISM）** | 管理员（UAC） | **中等风险** | 在 L1 基础上清空 `SoftwareDistribution\Download`、`Panther`、`Logs`、`Temp`、`WER`、`Minidump`、全 SID 回收站、升级残留（如 `Windows.old`）与传递优化缓存；确认系统稳定后再删升级残留 |
| **L3** | **完整清理（含 DISM `/ResetBase`）** | 管理员（UAC） | **较高风险** | 在 L2 基础上执行 `dism.exe /Online /Cleanup-Image /StartComponentCleanup /ResetBase`（耗时 10–30 分钟）；**会永久移除已安装 Windows 更新的卸载/回滚能力** |
| **L4** | **周期性自动清理（计划任务）** | 注册时 UAC，运行时静默最高权限 | **中高风险（无人值守）** | 按计划自动执行 L1+L2，满足阈值或周期条件时自动执行 L3；务必先完成 L0/L1 验证与 `protectPaths` 配置 |

```powershell
# L0：只读预览扫描
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-user.ps1 -DryRun

# L1：仅用户侧清理
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-periodic.ps1 -UserOnly

# L2：系统侧缓存清理（跳过 DISM / 可选保留 Windows 更新缓存）
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-system.ps1 -SkipDism
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-system.ps1 -SkipDism -KeepWinUpdateCache

# L3：完整清理并强制执行 DISM（高风险，请先备份）
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-periodic.ps1 -ForceDism

# L4：注册 / 修改 / 暂停 / 卸载计划任务（管理员 PowerShell）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Frequency Weekly -DayOfWeek Sunday -At "20:00"
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Frequency Daily -At "21:30"
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Disabled
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Uninstall

# 自动化只读自检（UTF-8 BOM、PS1 AST、JSON、JS、dashboard-data.js、HTTP+CSRF）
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
2. 关闭控制台窗口。
3. 直接删除项目文件夹即可，无注册表或常驻服务残留。
