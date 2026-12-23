# C 盘轻量化定期清理小工具

零依赖、纯 PowerShell 5.1 + 原生 HTML 可视化界面（基于 `.NET TcpListener`，不依赖 `http.sys` 或管理员权限），不影响现有 Windows 计划任务 `\C-Cleanup\C盘定期清理`。

## 快速使用

| 入口 | 用途 |
|---|---|
| `打开可视化控制台.cmd` | **推荐**：启动本地 HTML 控制台（仅 `127.0.0.1` 访问，关闭窗口即退出），可一键预览扫描、清理、修改配置、管理计划任务 |
| `dashboard.html` | 双击直接查看离线静态仪表盘（每次清理后自动更新 `dashboard-data.js`） |
| `启动C盘清理.cmd` | 命令行交互菜单（保留原有 1–5 项，新增 6/7 打开 HTML 控制台或仪表盘） |

## 核心文件

- `config.json`：可视化/文本双编辑配置（告警阈值、DISM 节流天数与空间阈值、14 类用户侧清理开关、永久保护路径）
- `cleanup-periodic.ps1`：定期任务入口（用户侧 → 系统侧 → 自动刷新 `dashboard-data.js`）
- `cleanup-C-user.ps1`：用户侧白名单缓存清理（支持 `-DryRun`，输出 `last-dryrun.json` / `last-user-run.json`）
- `cleanup-C-elevated-v2.ps1`：系统侧清理（WU 缓存、Panther/Logs/Temp/WER、回收站、按需 DISM；日志自动轮转并过滤进度条噪音）
- `install-cleanup-tasks.ps1`：注册/修复/卸载每周日 20:00 计划任务（移动文件夹后请重新运行一次）
- `build-dashboard.ps1`：生成 `dashboard-data.js` 快照数据
- `start-ui.ps1`：本地 HTTP 控制台服务（随机一次性令牌保护 POST 操作）

## 本次优化与修复（2026-12-23）

1. 移除 `cleanup-C-user.ps1` 中未使用的 `$before = SzGB 'C:\'` 全盘递归扫描，大幅缩短用户侧清理耗时。
2. 移除 `cleanup-C-elevated-v2.ps1` 中无效笔误路径 `C:\Windows\WindowUpdate`，并增加日志轮转及 DISM 进度条过滤。
3. 所有空间查询改为 `[System.IO.DriveInfo]`，避免调用缓慢的 CIM `Get-Volume`。
4. 新增 `config.json` 配置中心与 HTML 可视化仪表盘/交互控制台（支持浅色/深色主题、趋势图、明细搜索筛选、历史记录、日志查看）。
