<div align="center">

# C2Cleaning

**轻量化 · 零依赖 · 可逆安全的 Windows C 盘清理与整理工具**

纯 PowerShell 5.1 + 原生 HTML/CSS/SVG/JS（无需 Node.js、Python 或外部 CDN）

**🇨🇳 简体中文** · [🇺🇸 English](README.en.md)

[![Version](https://img.shields.io/badge/version-v2.3.2-blue)](CHANGELOG.json)
[![Platform](https://img.shields.io/badge/platform-Windows%2010%20%2F%2011-0078D4)](#环境要求)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)

</div>

---

> [!CAUTION]
> **使用前请务必阅读：备份与风险声明**
>
> 1. **先备份重要数据**：首次执行清理或开启定时任务前，请自行备份文档、桌面、下载、代码工程、剪辑草稿及聊天记录；执行管理员/系统级清理（L2/L3）前强烈建议确保 Windows **系统保护（还原点）** 已开启。
> 2. **注意不可逆风险**：清理应用缓存可能导致部分软件重新登录或重建组件；**`DISM /StartComponentCleanup /ResetBase`（L3）会永久移除已安装 Windows 更新的回滚能力**。
> 3. **先扫描再动手**：本工具按“原样”（AS IS）提供，请始终先运行只读的 **`增量扫描` / `重新扫描`** 并核对每条路径后再执行清理。

---

## 目录

- [核心亮点](#核心亮点)
- [环境要求](#环境要求)
- [5 步快速上手](#5-步快速上手)
- [UI 界面与 10 大标签页导览](#ui-界面与-10-大标签页导览)
- [安全兜底机制（后悔药与软隔离）](#安全兜底机制后悔药与软隔离)
- [权限分级与命令行用法](#权限分级与命令行用法)
- [项目结构](#项目结构)
- [默认保护范围与卸载](#默认保护范围与卸载)
- [开源协议](#开源协议)

---

## 核心亮点

| 能力 | 说明 |
| :--- | :--- |
| **Apple Liquid Glass 界面** | 浅色瓷感白玻璃 / 深色曜石钛金毛玻璃双主题，支持紫/蓝/绿主题色、中英文切换、`长辈模式` / `简约模式` / `专家模式` |
| **增量极速扫描** | 缓存未变更目录的大小与时间戳签名，二次扫描耗时对比 + 缓存命中数透明展示，随时可点 **「重新扫描」** |
| **清理前冲突检测** | 自动探测 Windows 更新、备份/还原与磁盘健康异常，提前警告并建议推迟 L2/L3 |
| **重复大文件雷达** | 克制查重 `≥20 MB` 用户大文件，跳过云占位与代码依赖，默认保留最新一份，支持 **3 选 1 处理** |
| **空间账本 + 反弹归因** | 记录预计 vs 实际释放、差额去向说明；自动对比清理前后快照，点出涨空间元凶并给出治本建议 |
| **插件化规则库** | 外置 `rules/*.json`（浏览器 / 开发与 AI / 国产应用 / 系统），按本机 C 盘实际状态动态显示开关，支持自定义目录 |
| **大文件雷达 + 迁移体检** | 只读扫描用户目录并识别 OneDrive 云占位；内置 `hiberfil.sys` / `pagefile.sys` / AI 缓存 / WSL 虚拟盘只读体检 |
| **卸载残留雷达** | 交叉比对注册表已安装列表与运行进程，标注 **高 / 中 / 低** 置信度与判断依据，默认仅勾选高置信度项 |
| **「归位」桌面整理助手** | 仅扫描 `Downloads` 与 `Desktop`，支持归入系统自带用户目录 / 桌面分类目录 / 非 C 盘归档，提供 **可撤销整理清单** |
| **统一 3 选 1 处理方式** | 大文件雷达、卸载残留、桌面整理均支持：**`永久清除`（默认·高危警告）** / **`移入软隔离`（非 C 盘·可恢复）** / **`移至回收站`** |
| **分级后悔药 + 低空间提醒** | L3（DISM）强制先建 `[C2Cleaning]` 系统还原点；定期任务低于阈值自动弹出 Windows Toast 提醒 |

---

## 环境要求

- **系统**：Windows 10 / Windows 11（自带 PowerShell 5.1，零第三方依赖）
- **浏览器**：Edge / Chrome 等现代浏览器（100% 离线可用，仅监听 `127.0.0.1` + 随机令牌）
- **权限**：
  - 查看面板 / 扫描 / 大文件雷达 / 卸载残留 / 桌面整理 / 用户侧清理：**普通用户（免 UAC）**
  - 系统侧清理 / DISM / 创建或清理还原点 / 注册或卸载计划任务：**管理员权限（UAC）**

---

## 5 步快速上手

### 1. 获取程序

```powershell
git clone https://github.com/Can-Guo/C2Cleaning.git
cd C2Cleaning
```

> 也可以直接前往 [GitHub Releases](https://github.com/Can-Guo/C2Cleaning/releases) 下载单文件 **`C2Cleaning-v2.3.2-win-x64.exe`** 双击运行（自动解压至 `%LOCALAPPDATA%\C2Cleaning`，升级时保留 `config.json`、`logs/`、`history/`）。若启用计划任务，请勿随意移动目录。

### 2. 启动控制台

双击根目录 **`打开可视化控制台.cmd`**（不弹 UAC，关闭窗口或点击网页右上角 `⏻` 即退出，无后台常驻）。

### 3. 运行扫描核对路径

在默认 **简约模式** 首页点击 **`增量扫描`**（主题色主按钮），或 **`重新扫描`**（强制全量重算），先核对预计可释放空间与每一条路径。

### 4. 按需勾选执行清理

点击暖色清理按钮 **`用户侧清理`** 或 **`完整清理 (UAC)`**，弹窗中每一行最右侧均可取消勾选（仅跳过本次，不改 `config.json`）。如想更稳妥，可开启弹窗底部的 **「软隔离（可逆）」**。

### 5. （可选）配置周期性自动清理

切换到 **专家模式 → 周期与配置**，设定频率/时间/分类开关、非 C 盘 **软隔离目录** 与 **「归位」归档目录**、保护关键字后点击 **「保存并同步计划任务 (UAC)」**。

---

## UI 界面与 10 大标签页导览

顶部导航栏提供 **`长辈模式 | 简约模式 | 专家模式`** 三段式切换（默认简约模式，自动记忆；独立于右侧紫/蓝/绿主题色）：

- **长辈模式**：大字体、仅保留安全 L1 清理、禁用 L2/L3，支持一键复制 **脱敏安心体检报告**（自动隐藏用户名、电脑名与完整路径）。
- **简约模式**：仅保留核心双卡片（磁盘空间 / 周期维护状态）与底部一句状态摘要（**「你的C盘状态：…」** 提示预计可用天数、最大膨胀元凶与安全可释放量），右侧 **`专家模式 · 10 页 ›`** 一键展开。
- **专家模式**（10 个分段胶囊标签页）：

| 标签页 | 主要功能 |
| :--- | :--- |
| **总览** | 磁盘环形图、分组双色操作按钮（扫描组 / 清理组）、可用空间趋势、分类释放构成、**膨胀归因榜（Growth Diff）** |
| **待清理清单** | 按关键字 / 分类 / 范围 / 风险等级（`safe`/`low`/`caution`/`high`）筛选，支持 **「仅看 >0」** 与运行中进程占用提示 |
| **大文件雷达** | Top 大文件（标注 OneDrive 云占位）与大目录定位，支持勾选后 **3 选 1 处理**；底部附只读 **治本迁移体检** |
| **卸载残留** | 孤儿文件夹置信度评估（高/中/低）与判断依据，默认仅勾选高置信度项，支持 **3 选 1 处理** |
| **桌面整理** | 仅扫描 `Downloads` 与 `Desktop`，支持 **系统自带用户目录 / 桌面分类目录 / 非 C 盘归档**、**可撤销整理清单** 与 **3 选 1 清理** |
| **历史记录** | 周期清理历史表、**软隔离区（恢复 / 清空）**、**「后悔药」系统还原点**（手动创建 / 过期清理 / 剩余天数） |
| **周期与配置** | 计划任务参数、阈值与日志策略、一级标题 **软隔离目录** 与 **「归位」归档目录**、动态分类开关 + 展开本地路径、**自定义清理目录** |
| **运行日志** | 切换查看定期 / 用户侧 / 系统侧日志，支持自动滚到底部与一键复制 |
| **文档指南** | 离线渲染中英文 README，支持刷新与查看源码 |
| **版本历史** | 离线读取 `CHANGELOG.json`，按 **最新 → 初始** 双语时间线展示历次更新 |

---

## 安全兜底机制（后悔药与软隔离）

### 「后悔药」系统还原点分级策略

| 清理等级 | 是否创建还原点 | 失败处理 |
| :--- | :--- | :--- |
| **L1 用户侧清理** | 不需要（软隔离兜底） | — |
| **L2 系统侧清理（跳过 DISM）** | **默认创建** | 暂停并弹窗由你决定是否跳过继续 |
| **L3 完整清理（含 DISM `/ResetBase`）** | **必须创建** | **强制中止（`exit 43`），不允许跳过** |

> 还原点均带 **`[C2Cleaning]`** 前缀标记，默认保留 **7 天**（可配置）；到期清理时**仅移除本工具创建的还原点，绝不触碰系统或用户自建还原点**。

### 软隔离区与整理撤销

- **软隔离目录**：默认自动选择可用空间最大的非 C 盘（如 `E:\C2Cleaning_Quarantine`），也可在「周期与配置」手动指定（严格禁止设为 C 盘），默认保留 7 天，可在 **历史记录 → 软隔离区** 一键恢复。
- **桌面整理撤销**：每次整理均记录批次清单（`history/organizer-batches.json`），随时一键恢复到原位置。

---

## 权限分级与命令行用法

| 等级 | 模式 | 权限 | 风险 | 说明 |
| :---: | :--- | :--- | :--- | :--- |
| **L0** | 只读扫描 / 雷达 | 普通用户 | 无 | 仅生成预览/雷达快照，不删除任何文件 |
| **L1** | 仅用户侧清理 | 普通用户 | 低 | 按规则清理 `AppData` 白名单缓存、临时文件与当前用户回收站 |
| **L2** | 系统侧缓存清理 | 管理员 | 中 | 额外清理 WU 下载缓存、`Panther`、`Logs`、`Temp`、`WER`、`Minidump` 等 |
| **L3** | 完整清理（含 DISM） | 管理员 | 较高 | 在 L2 基础上执行 `DISM /ResetBase`（耗时 10–30 分钟，不可回滚更新） |
| **L4** | 计划任务定期清理 | 静默最高权限 | 中高 | 按设定频率自动运行并支持低空间 Toast 提醒 |

```powershell
# L0：只读增量预览 / 强制全量预览 / 大文件雷达 / 卸载残留 / 桌面整理
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-user.ps1 -DryRun
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-user.ps1 -DryRun -FullScan
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\scan-radar.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\scan-leftovers.ps1 -Action scan
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\organize-files.ps1 -Action scan

# L1 / L2 / L3：清理执行
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-periodic.ps1 -UserOnly
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-system.ps1 -SkipDism
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-periodic.ps1 -ForceDism

# L4：计划任务（管理员 PowerShell）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Frequency Weekly -DayOfWeek Sunday -At "20:00"
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Disabled
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-task.ps1 -Uninstall

# 测试低空间 Toast 与自动化自检
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\core\cleanup-periodic.ps1 -TestToast
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\verify.ps1
```

---

## 项目结构

```text
C2Cleaning/
├── 打开可视化控制台.cmd           # 推荐入口：启动本地 HTML 交互控制台
├── 启动C盘清理.cmd               # 命令行交互菜单入口
├── README.md / README.en.md     # 中英文双语文档
├── CHANGELOG.json               # 版本历史单一数据源（UI 离线读取）
├── LICENSE                      # MIT License（© 2026 Can-Guo）
├── config.json                  # 统一配置（周期、阈值、软隔离、还原点、分类、保护路径）
├── rules/                       # 插件化 JSON 规则库（browsers / dev-ai / cn-apps / system）
├── src/
│   ├── launcher/Program.cs      # 零依赖单文件 EXE 启动器源码
│   ├── ui/dashboard.html        # 零依赖 Liquid Glass HTML 控制台
│   └── core/                    # 清理、增量缓存、雷达、卸载残留、归位、软隔离、还原点脚本
├── scripts/                     # start-ui / start-cleanup / install-task / build-exe
├── tests/verify.ps1             # 25 项自动化只读自检
├── logs/                        # 运行日志（自动轮转，.gitignore 忽略）
└── history/                     # 快照、隔离索引、归位批次、还原点记录（.gitignore 忽略）
```

---

## 默认保护范围与卸载

**默认绝不触碰**：
- 个人库目录（`Documents`、`Desktop`、`Downloads`、`Pictures`、`Videos`、`Music`）及 OneDrive 云占位
- 已安装程序目录（`Program Files`、`Program Files (x86)`、`AppData\Local\Programs`）
- 聊天记录数据库、浏览器书签/密码/Cookie、编辑器 `User` 配置
- Windows 核心系统目录（`System32`、`C:\Windows\Installer`、Defender 等）

**彻底卸载**：
1. 如启用过定时任务，在控制台点击 **「卸载计划任务」**（或管理员执行 `.\scripts\install-task.ps1 -Uninstall`）。
2. 如启用过软隔离区，先在「历史记录」恢复或清空所有隔离批次。
3. 关闭控制台窗口，直接删除仓库文件夹即可——无注册表残留、无后台服务。

---

## 开源协议

基于 [MIT License](LICENSE) 开源（Copyright © 2026 Can-Guo）。
