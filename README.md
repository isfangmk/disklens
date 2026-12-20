# DiskLens · 磁盘透视

[![Repo](https://img.shields.io/badge/GitHub-isfangmk%2Fdisklens-181717?logo=github&logoColor=white)](https://github.com/isfangmk/disklens)
[![Platform](https://img.shields.io/badge/platform-macOS%2013%2B-111418?logo=apple&logoColor=white)](#构建与运行)
[![Swift](https://img.shields.io/badge/Swift-5.8-F05138?logo=swift&logoColor=white)](#架构与技术实现)
[![C11](https://img.shields.io/badge/engine-C11-00599C?logo=c&logoColor=white)](#性能实测)
[![Release](https://img.shields.io/github/v/release/isfangmk/disklens?display_name=tag)](https://github.com/isfangmk/disklens/releases/latest)
[![License](https://img.shields.io/badge/license-MIT-3DA639)](LICENSE)
[![Dependencies](https://img.shields.io/badge/dependencies-none-6FF2CB)](#构建与运行)

> 看清每一字节的去向。

DiskLens 是一款为 macOS 打造的原生磁盘空间分析应用：**C 语言多线程扫描引擎** + **SwiftUI 原生界面**，在几秒内透视整块磁盘，用矩形树图、旭日图、列表和大文件榜单把占用情况变得一目了然，并按固定安全规则给出**清理建议**（能释放多少、哪些可以放心清理）。所有分析完全在本机完成，不联网、不上传任何数据。

![概览](docs/screenshots/overview.png)

## 目录

- [亮点](#亮点)
- [界面预览](#界面预览)
- [功能说明](#功能说明)
- [性能实测](#性能实测)
- [架构与技术实现](#架构与技术实现)
- [构建与运行](#构建与运行)
- [快捷键与交互](#快捷键与交互)
- [测试与基准](#测试与基准)
- [自动化环境变量](#自动化环境变量)
- [隐私说明](#隐私说明)
- [已知限制](#已知限制)
- [参与贡献](#参与贡献)
- [许可证](#许可证)

## 亮点

- **快**：全盘 56.4 GB / 67 万文件 / 90 万条目，引擎扫描耗时 **3.84–4.25 秒**（含构建对象图谱的墙钟约 4.04–4.43 秒，随系统元数据缓存浮动）。修改时间随 `getattrlistbulk(2)` 顺带读取，不增加系统调用；扫描过程中实时显示文件数、目录数、已发现大小、当前路径。
- **好用**：概览仪表盘、全盘占比环、矩形树图、旭日图、可排序列表（含修改时间列）、当前文件夹 Top 100 大文件（可按大小或最久未修改排序）、文件夹内搜索、**文件洞察页**（按扩展名统计 9 类文件类型占比与各类型最大文件、按修改时间 5 个预设筛选）、**清理建议页**（7 类白名单规则、风险分级、预计可释放合计，删除复用确认弹窗 → 系统废纸篓）、悬停提示、右键菜单、拖放文件夹、面包屑导航、在访达中显示、移到废纸篓（需确认）。
- **好看**：深色 / 浅色 / 跟随系统三套外观，统一的语义化设计令牌（`Theme.swift`），光晕渐变、细腻的分层配色、流畅的动效；1460×920 窗口内完整呈现概览、图表、检视器、文件洞察与清理建议，1180×760 最小窗口下布局不溢出。
- **原生**：纯 SwiftUI + 少量 AppKit（`NSViewRepresentable` 处理鼠标追踪与悬停），图标由脚本程序化生成，`.app` 由脚本从源码直接编译打包，不依赖 Xcode 工程或第三方依赖。
- **克制**：不追踪、不联网、不需要管理员权限；文件类型只按扩展名归类，时间筛选只读扫描时的修改时间，不读取文件内容；清理建议只依据扫描结果中的路径、大小与修改时间，不做内容哈希 / 重复文件检测；删除只走系统废纸篓且必须逐项确认，不提供「一键全清」或应用内清空废纸篓。

## 界面预览

| 概览（深色） | 全盘分析完成后 |
| --- | --- |
| ![概览](docs/screenshots/overview.png) | ![概览·已分析](docs/screenshots/overview-analyzed.png) |

| 矩形树图 | 旭日图 |
| --- | --- |
| ![矩形树图](docs/screenshots/treemap.png) | ![旭日图](docs/screenshots/sunburst.png) |

| 列表视图 + 检视器 | 当前文件夹 Top 100 大文件 |
| --- | --- |
| ![列表](docs/screenshots/list.png) | ![大文件](docs/screenshots/large-files.png) |

| 文件夹内搜索 | 悬停占用提示 |
| --- | --- |
| ![搜索](docs/screenshots/search.png) | ![悬停提示](docs/screenshots/tooltip.png) |

| 移入废纸篓确认 | 扫描进行中（浅色） |
| --- | --- |
| ![移到废纸篓确认](docs/screenshots/delete-confirm.png) | ![扫描中](docs/screenshots/scanning-light.png) |

| 浅色主题 · 概览 | 浅色主题 · 矩形树图 | 浅色主题 · 列表 |
| --- | --- | --- |
| ![浅色概览](docs/screenshots/overview-light.png) | ![浅色树图](docs/screenshots/treemap-light.png) | ![浅色列表](docs/screenshots/list-light.png) |

## 功能说明

### 概览仪表盘
- **实时容量环**：读取所选宗卷的总容量 / 可用空间 / 文件系统类型，用占比环与图例展示；点击「全面扫描」或快速卡片即可开始分析。
- **快速分析**：应用程序、桌面、下载、文稿、资源库、图片、影片、音乐 8 个常用位置；分析完成后直接显示各位置占用大小与「✓ 已分析」状态。
- **最近扫描**：记录最近的分析目标、占用大小、耗时与时间，点击即可重新扫描。
- **磁盘洞察**：扫描完成后展示占用构成环（Users / Applications / System / 私有目录 / 系统及其他 / 可用空间）以及最大占用分类、最大文件、可用空间提示。
- **拖放**：把任意文件夹拖到窗口中即可开始分析。

### 空间分析
- **矩形树图**：Squarified（Bruls 算法）嵌套矩形树图，按占用面积分配空间，父子层级内嵌呈现，带标题条、自适应标签与聚合格（「其他 N 项」）。悬停高亮并显示浮动提示，单击选中，双击进入文件夹。
- **旭日图**：最多 4 层同心环，角度从 12 点钟方向顺时针展开，外圈为宽扇区提供引导标签；中心显示当前目录与总大小（悬停时显示扇区详情）。
- **列表**：可按名称 / **修改时间** / 大小 / 占比 / 项目数排序，显示图标、类型副标题、修改时间、占比条与百分数；「修改时间」列表头可点击在升序 / 降序间切换，与名称、大小、项目排序各自独立，默认仍按大小降序。日期在当年显示 `M月d日`，跨年显示 `yyyy-MM-dd`。选中行高亮并联动检视器；右键菜单提供「进入文件夹 / 在访达中显示 / 复制路径 / 移到废纸篓」。
- **大文件**：从面包屑所在文件夹（递归包含子文件夹）挑出最大的 100 个文件，给出合计占用、所在路径与占当前文件夹的比例；位于扫描根目录时即全盘 Top 100。可在「按大小」（默认）与「最久未修改」之间切换排序：后者仍以这 100 个文件为数据源，但按修改时间从旧到新排列，并在每行显示修改时间与副标题说明。支持定位到所在文件夹并在列表中选中（双击或在访达中显示），以及移到废纸篓。
- **搜索**：`⌘F` 打开顶部搜索框，边输入边在**面包屑所在文件夹**（递归包含子文件夹）中检索名称，按占用从大到小返回前 120 项，展示类型标签、相对当前文件夹的路径与占当前文件夹的比例；位于扫描根目录时即搜索整个扫描结果。点击结果会自动进入对应文件夹并选中。
- **检视器**：常驻右侧，显示当前选中项或当前目录的名称、类型、路径（可一键拷贝）、占用空间（已分配）与逻辑大小、占扫描总量比例、包含文件 / 直接子项 / 子文件夹数量、占用最大的子项列表，以及「进入文件夹」「在访达中显示」「移到废纸篓…」操作。

### 文件洞察
- 侧栏工作台第三项「文件洞察」（`AppRoute.insights`）在完成扫描后启用，并在右侧显示已归类类型数徽标（如 `9 类`）；无扫描结果时置灰。顶栏副标题同步显示扫描范围、已归类项数与最大类型占比。页面顶部提供「类型分布 / 时间筛选」分段切换，只使用扫描结果中的名称、大小与修改时间，不读取文件内容、不联网。
- **类型分布**：`FileTypeAnalyzer` 按扩展名将非空文件归为 9 类固定分类——图像、视频、音频、文稿、代码与配置、压缩包、磁盘映像与安装包、应用与包、其他。包目录（`.app`、`.framework`、`.photoslibrary` 等）整体计入「应用与包」，其内部文件不重复统计；普通目录、零字节文件与已移除节点忽略。分类按占用降序排列（并列按固定分类顺序），每类保留最大的 20 个文件。
- 页面顶部汇总已归类占用、项目数与堆叠占比条（悬停查看各类占用与百分比），下方为自适应分类卡片（图标、类型名、占比、占比条、占用、项目数）；点击卡片切换选中类型，底部详情区展示该类合计占用与最大文件列表（显示修改时间、相对该类最大文件的占比与占全部已归类文件的比例）。
- **时间筛选**：提供 5 个预设——最近 7 天、最近 30 天（含边界 `>=`）、超过 180 天、超过 365 天（严格 `<`）以及「大且旧」（占用 > 100 MB 且超过 365 天未修改）；仅匹配占用非零、具有修改时间的有效文件（包含包内文件，与搜索 / 大文件口径一致）。页面显示匹配合计占用、匹配文件总数与按占用降序的前 100 个文件；超过 100 项时以「仅显示前 100 项」提示，无匹配时显示空态。
- **行内操作**：类型详情与时间筛选列表中的每个文件行都支持定位到所在文件夹（跳转到「空间分析」列表并选中）、在访达中显示、移到废纸篓按钮，以及右键菜单（定位、在访达中显示、复制路径、移到废纸篓…）。删除复用二次确认弹窗 → 系统废纸篓 → Toast 流程，完成后统计、列表、侧栏徽标与顶栏副标题随数据版本自动重算。

### 清理建议
- 侧栏工作台第四项「清理建议」（`AppRoute.cleanup`）在完成扫描后启用，并在右侧显示合计可释放大小徽标；无扫描结果时置灰。顶部汇总条展示预计可释放大小、命中规则数与当前扫描范围。
- 规则完全基于**固定主目录路径白名单**与当前 `ScanResult` 内的节点，不读取文件内容、不调用新的磁盘接口、不联网；扫描范围不包含对应位置时自动忽略：

  | 规则 | 位置（相对用户主目录） | 风险 | 说明 |
  | --- | --- | --- | --- |
  | Xcode DerivedData | `Library/Developer/Xcode/DerivedData` | 可安全清理 | 构建中间产物，删除后下次构建自动重建 |
  | Xcode DeviceSupport | `Library/Developer/Xcode/{iOS,watchOS,tvOS} DeviceSupport`（存在的合并为一条） | 可安全清理 | 旧设备调试符号，连接设备时会重新生成 |
  | 开发工具缓存 | `.npm/_cacache`、`Library/Caches/Homebrew`、`Library/Caches/pip`、`Library/Caches/CocoaPods`（合并为一条） | 可安全清理 | 包管理器下载缓存，可重新下载 |
  | 应用缓存 | `Library/Caches` | 清理前请确认 | 应用缓存目录，删除后部分应用需要重新登录或重新加载数据 |
  | 日志 | `Library/Logs` | 清理前请确认 | 诊断日志，保留有助于排查问题 |
  | 旧下载 | `Downloads` 中「大于 100 MB（十进制）且超过 180 天未修改」的文件，按大小取前 20 个 | 清理前请确认 | 依赖修改时间，删除前请确认 |
  | 废纸篓 | `.Trash` | 仅查看 | 仅显示占用并提供「打开废纸篓」，应用内不提供清空 |

- 每条规则卡片包含标题、风险徽章、说明与合计大小；命中行显示图标、名称、路径、大小、修改时间，以及「在访达中显示」「移到废纸篓…」。废纸篓行只显示「在访达中显示」「打开废纸篓」。
- 「移到废纸篓…」复用现有的二次确认弹窗 → `NSWorkspace.recycle` → Toast 流程，确认后文件进入系统废纸篓、该行与卡片自动消失，侧栏合计同步更新；取消则不做任何修改。
- 缺失的路径、大小为 0 的条目与已移除的节点不会展示；若扫描范围内没有任何命中，页面显示空态「当前扫描范围不包含可清理的常见位置，试试扫描个人目录或整块磁盘」。

### 扫描
- 多线程 + `getattrlistbulk(2)` 批量读取属性，单次系统调用可获取大量目录项的元数据（含修改时间 `ATTR_CMN_MODTIME`、逻辑大小与已分配大小），避免逐文件 `lstat`。
- 默认线程数为 `min(8, CPU 核数)`（至少 2 个），任务队列动态调度，跳过符号链接、默认不跨文件系统。
- 扫描 `/` 时自动跳过 `/System/Volumes`、`/Volumes`、`/dev`、`/private/var/vm` 等虚拟 / 重复挂载位置。
- 无权限或读取失败的目录会被跳过并计入「跳过」计数，不影响整体结果（有读取错误的目录会标记为部分结果）。
- 扫描中可随时「取消扫描」；完成后可一键「重新扫描」。

### 删除与安全
- 「移到废纸篓…」只对扫描结果中的真实文件 / 文件夹开放（包括文件洞察与清理建议页中的命中项），且**必须**在确认弹窗中点击「移到废纸篓」才会执行；扫描根目录与挂载点不可移除。
- 删除通过系统 `NSWorkspace.recycle` 移入废纸篓，文件可在访达的废纸篓中恢复；删除后界面立即更新占用、计数与分享比例，并弹出「已移到废纸篓 · 释放 X」提示；文件洞察的统计 / 列表与清理建议页、侧栏徽标都会随数据版本自动重算。
- 清理建议只覆盖白名单中的常见位置，永远不包含 Xcode `Archives`、`Application Support` 或 `MobileSync/Backup`；废纸篓仅提供「打开废纸篓」，不在应用内清空；不提供自动删除、一键全清、自定义规则或清理历史。
- 即使删除完成时分析结果已被新的扫描替换，也不会误改新结果（详见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) 中的删除流程）。

### 外观
- 默认深色，支持浅色与跟随系统；顶栏右上角一键切换。
- 主题偏好保存在 `UserDefaults`（`disklens.appearance`），也可用命令行切换：
  ```bash
  defaults write com.disklens.app disklens.appearance -string light   # dark / light / system
  ```

## 性能实测

测试环境：Apple M2（8 核）、macOS 13.5.2、APFS、`-O3` / `-O -whole-module-optimization` 构建。数据为 2026-12-19 的实测（多次运行范围，含修改时间采集）。

| 扫描目标 | 墙钟耗时 | 引擎耗时 | 已分配大小 | 文件数 | 目录数 | 条目总数 | 跳过 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `/`（整盘，含跳过列表） | **4.04–4.43 s** | 3.84–4.25 s | 55.1–56.4 GB | 670,239–670,575 | 235,541–235,623 | 905,780–906,198 | 302–304 |
| `~`（个人目录） | **1.09 s** | 1.04 s | 22.0 GB | 190,694 | 32,795 | 223,489 | 49 |

- 应用内摘要栏显示的引擎耗时与上表一致（约 3.8–4.3 秒），满足全盘引擎耗时保持在 4.3 秒以内的目标；`ATTR_CMN_MODTIME` 与大小、类型在同一次 `getattrlistbulk(2)` 调用中返回，不增加系统调用。
- 耗时主要花在文件系统元数据读取上；对象图谱（约 90 万个 `FileNode`）在后台线程构建，不阻塞界面。
- 重复扫描同一目标时受系统元数据缓存影响，耗时会进一步下降（上表范围即包含冷热缓存差异）。
- 「大文件」视图的 Top 100 选取采用有界最小堆（$O(n)$、$O(k)$ 内存）：在约 67 万个文件中选取全盘 Top 100 实测约 **12 ms**，切换视图无需等待；「最久未修改」只对这 100 项做内存排序。

复现方式见[测试与基准](#测试与基准)。

## 架构与技术实现

```
Sources/
├── CDiskScanner/     C11 扫描引擎（工作队列、getattrlistbulk、修改时间、聚合、进度、取消）
├── DiskLensKit/      Swift 模型与算法库（Scanner 封装、FileNode / ScanResult、文件类型统计与时间筛选 FileInsights、清理建议规则引擎 CleanupAdvisor、树图与旭日图布局、格式化）
└── DiskLens/         SwiftUI + AppKit 应用（Models：状态、类型、启动选项；UI：主题、组件与各页面，含 InsightsView、CleanupView）
Tests/
├── ManualTests/      独立测试套件（scripts/test_kit.sh 与 CI 使用，不依赖 XCTest / SwiftPM）
└── DiskLensKitTests/ 同一批行为的 XCTest 版本（CI 的 swift test 与完整 Xcode 工具链使用）
scripts/              构建、测试、图标生成与窗口查询脚本
docs/                 架构文档与界面截图
Resources/            应用图标（AppIcon.icns、icon-1024.png）
```

- **扫描引擎**：工作队列 + `getattrlistbulk`，不跟随符号链接、默认不跨文件系统，`realpath` 归一化跳过路径；节点表扁平存储（父节点永远在子节点之前），完成后单趟逆序累加得到子树大小、文件数与目录数；取消通过原子标志即时生效。每个节点随批量属性读取记录修改时间（`DLNode.modifiedAt`，Unix 秒，0 表示不可用）。
- **DiskLensKit**：`DiskScanTask` 在后台线程轮询进度并把扁平节点表构建成 `FileNode` 对象图（含 `modifiedAt: Date?`）；`ScanResult` 维护 `id → FileNode` 查找表、路径查找、搜索、大文件与删除记账（校验节点归属，拒绝跨结果误删）；`FileInsights` 只读扫描元数据，`FileTypeAnalyzer` 按扩展名与包标记汇总 9 类类型占用、占比与每类前 20 大文件，`FileTimeQuery` 按 5 个修改时间预设返回匹配汇总与占用最大的前 100 个文件；`CleanupAdvisor` 仅通过 `node(atPath:)` 在扫描结果内匹配 7 条主目录白名单规则，输出带风险分级与合计大小的清理建议；`TreemapLayoutEngine` 实现 Squarified 嵌套树图与聚合格；`SunburstLayoutEngine` 生成 4 层环形布局。
- **应用层**：`AppModel` 统一管理扫描代际、历史、导航、搜索缓存、洞察缓存、清理建议缓存与删除流程；图表用 `Canvas` 自绘 + `NSView` 鼠标追踪（`MouseArea`）完成悬停、选中与双击；`InsightsView` 用分段切换组合类型卡片 / 堆叠占比条与时间筛选列表，复用 `LargeFileRow` 行内操作；`CleanupView` 展示汇总条、规则卡片与空态；`LaunchOptions` 封装自动化环境变量（含 `DISKLENS_ROUTE=overview|analyze|insights|cleanup` 与洞察页初始状态）。

完整说明（数据结构、线程模型、聚合算法、删除时序、测试策略与设计取舍）见 **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)**。

## 构建与运行

### 下载安装

从 [GitHub Releases](https://github.com/isfangmk/disklens/releases/latest) 下载最新版本：

| 文件 | 说明 |
| --- | --- |
| `DiskLens-<版本>.dmg` | 打开后把 DiskLens 拖入「应用程序」（内置 Applications 快捷方式） |
| `DiskLens-<版本>-macOS.zip` | 应用包压缩版，解压后直接运行 |
| `SHA256SUMS.txt` | 以上文件的 SHA-256 校验值 |

系统要求 macOS 13 Ventura 及以上。应用为 ad-hoc 签名，首次打开如被 Gatekeeper 拦截，请右键选择「打开」，或执行 `xattr -dr com.apple.quarantine /Applications/DiskLens.app`。

> 发布由标签自动触发：推送 `v*` 标签后 `.github/workflows/release.yml` 会自动运行测试、构建并校验 `.app` / DMG、生成 ZIP 与校验和，并用 `CHANGELOG.md` 中对应版本的条目作为说明创建 GitHub Release。版本号统一维护在仓库根目录的 `VERSION` 文件中。

### 从源码构建

**环境要求**：macOS 13 及以上、Xcode Command Line Tools（`xcode-select --install`）。不需要 Xcode IDE、SwiftPM 联网或任何第三方依赖。

```bash
# 0. 获取源码
git clone https://github.com/isfangmk/disklens.git
cd disklens
```

```bash
# 构建 dist/DiskLens.app 并做 ad-hoc 签名
./scripts/build_app.sh

# 构建并安装到 /Applications
./scripts/build_app.sh --install

# 构建、生成 dist/DiskLens-1.2.0.dmg 并安装
./scripts/build_app.sh --dmg --install

# 重新生成应用图标（Resources/icon-1024.png + Resources/AppIcon.icns）
./scripts/make_icon.sh
```

也可以使用 `Makefile` 快捷方式：`make build`、`make test`、`make bench`、`make dmg`、`make install`、`make icon`、`make run`、`make clean`。

构建完成后直接双击 `dist/DiskLens.app`（或 `/Applications/DiskLens.app`），或命令行启动：

```bash
open -a /Applications/DiskLens.app
```

> `Package.swift` 为使用完整 Xcode 工具链的贡献者保留（`swift build` / `swift test`）。本机仅用 Command Line Tools 时使用 `scripts/` 下的脚本（不依赖 XCTest）；CI 与发布流水线同时运行 `./scripts/test_kit.sh` 与 `swift test`，两套测试保持一致。

## 快捷键与交互

| 操作 | 方式 |
| --- | --- |
| 打开文件夹… | `⌘O`，或拖放文件夹到窗口，或顶栏「打开文件夹」 |
| 重新扫描当前目标 | `⌘R`，或顶栏「重新扫描」 |
| 搜索 | `⌘F`，或顶栏搜索框 |
| 切换视图（树图 / 旭日图 / 列表 / 大文件） | `⌘1` `⌘2` `⌘3` `⌘4` |
| 列表排序（名称 / 修改时间 / 大小 / 项目） | 点击列表表头；再次点击切换升序 / 降序 |
| 大文件排序（按大小 / 最久未修改） | 列表右上角分段切换按钮 |
| 文件洞察 | 侧栏工作台「文件洞察」；「类型分布 / 时间筛选」切换，点击分类卡片切换类型，点击时间预设筛选；文件行支持定位 / 在访达中显示 / 移到废纸篓 |
| 清理建议 | 侧栏工作台「清理建议」；命中项可「在访达中显示」或「移到废纸篓…」，废纸篓行仅「打开废纸篓」 |
| 选中条目 / 扇区 | 单击 |
| 进入文件夹 | 双击（列表、树图、旭日图均可），或检视器「进入文件夹」，或面包屑 |
| 返回上一级 | 顶栏 / 面包屑左侧返回按钮 |
| 取消选中 | 单击空白处 / 图表空白区域 |
| `Esc` | 依次：清除搜索 → 取消选中 → 返回上一级（有选中项时先取消选中） |
| 悬停查看占用详情 | 鼠标悬停在树图 / 旭日图扇区或容量环上 |
| 在访达中显示 / 复制路径 / 移到废纸篓 | 检视器按钮，或列表 / 大文件行右键菜单；清理建议行内按钮 |

## 测试与基准

```bash
# 编译 C 引擎 + DiskLensKit 并运行全部检查
./scripts/test_kit.sh

# 追加合成基准与真实目录基准
./scripts/test_kit.sh --bench
./scripts/test_kit.sh --bench-root /

# 或直接使用已编译的测试二进制
.build/manual/disklens-tests --bench --bench-root /

# 使用完整 Xcode 工具链运行 XCTest 套件（与 CI 相同）
swift test
```

检查覆盖：字节 / 百分比 / 日期格式化（含 `M月d日` / `yyyy-MM-dd`）、Squarified 树图与旭日图布局不变量（面积守恒、无重叠、覆盖完整、排序与聚合上限）、真实 fixture 扫描（大小、文件数、目录数、修改时间秒级精度、符号链接、隐藏文件、跳过路径、错误目录）、文件类型统计与时间筛选（9 类扩展名归类、包整体计入且不重复、零字节 / 目录 / 已移除节点忽略、分类排序与占比、每类 Top-K 并列与截断、5 个时间预设的精确边界、修改时间为空 / 未来 / 移除后重算、真实 fixture 洞察查询）、清理建议规则引擎（7 条白名单规则、风险与动作、路径合并、旧下载 100 MB / 180 天严格边界与前 20 限制、缺失与 0 大小忽略、删除后的重算、非主目录扫描为空、不包含 Archives / Application Support / MobileSync）、删除记账与跨结果节点拒绝、任务生命周期（取消、非阻塞释放）等；独立套件与 XCTest 套件同步覆盖上述行为（共 473 项独立检查，基准模式另加 1 项）。CI（`.github/workflows/ci.yml`）在 macOS 13 上运行两套测试并构建、校验 `.app`。

## 自动化环境变量

以下环境变量用于自动化截图与端到端验证（可用 `open -n dist/DiskLens.app --env KEY=VALUE ...` 传入）：

| 变量 | 作用 |
| --- | --- |
| `DISKLENS_AUTOSCAN=/路径` | 启动后自动扫描指定路径（支持 `~`） |
| `DISKLENS_AUTOSCAN_VOLUME=1` | 把自动扫描的目标视为宗卷路径（不传时按已挂载宗卷自动判断） |
| `DISKLENS_AUTOSCAN_NAME=名称` | 覆盖自动扫描目标的显示名 |
| `DISKLENS_VIEW=treemap\|sunburst\|list\|largeFiles` | 首次扫描完成后切换视图 |
| `DISKLENS_FOLDER=相对路径或绝对路径` | 首次扫描完成后进入指定文件夹（如 `Library`、`/Applications`） |
| `DISKLENS_FOCUS=相对路径或绝对路径` | 首次扫描完成后选中指定条目 |
| `DISKLENS_SEARCH=关键字` | 首次扫描完成后预填并打开搜索（范围为当前面包屑文件夹；可与 `DISKLENS_FOLDER` 组合） |
| `DISKLENS_ROUTE=overview\|analyze\|insights\|cleanup` | 首次扫描完成后进入指定页面（默认进入空间分析；`insights` 打开文件洞察页，`cleanup` 打开清理建议页） |
| `DISKLENS_INSIGHTS_SECTION=types\|time` | 文件洞察页初始标签页（`types` 类型分布 / `time` 时间筛选），配合 `DISKLENS_ROUTE=insights` |
| `DISKLENS_INSIGHTS_CATEGORY=images\|video\|audio\|documents\|code\|archives\|diskImages\|applications\|other` | 类型分布页初始选中的分类卡片 |
| `DISKLENS_INSIGHTS_FILTER=recent7\|recent30\|older180\|older365\|largeOld` | 时间筛选页初始选中的预设（也接受枚举 rawValue，如 `recent30Days`、`olderThanOneYear`、`largeAndOld`） |

除 `DISKLENS_AUTOSCAN*` 外，其余选项只在**首次**扫描完成后应用一次，之后的重新扫描与交互不受影响。

## 隐私说明

- 所有扫描、布局、搜索、清理建议与删除都在本机完成，应用不包含任何网络请求代码，也不收集遥测或使用统计。
- 只读取文件系统的元数据（名称、类型、逻辑大小、已分配大小、文件数、修改时间），不读取文件内容；文件类型只按名称扩展名归类，时间筛选只比较修改时间。
- 清理建议只依据当前扫描结果中的路径、名称、大小与修改时间生成，不访问扫描结果之外的磁盘位置；没有内容哈希、重复文件检测或云端规则。
- 应用偏好与扫描历史仅保存在本机 `UserDefaults`（`com.disklens.app`），历史只记录路径、名称、大小与耗时。

## 已知限制

- **ad-hoc 签名**：应用未经过 Apple 公证。首次打开如被 Gatekeeper 拦截，请右键选择「打开」，或执行 `xattr -dr com.apple.quarantine /Applications/DiskLens.app`。
- **系统保护目录**：受 TCC 保护的目录（如「照片」图库、邮件、信息等）在未授权时会被跳过并计入「跳过」或标记为部分结果；首次访问桌面 / 文稿 / 下载等位置时系统可能弹出权限询问。
- **硬链接**：同一文件的多个硬链接按目录项分别计入，可能略高于实际占用；APFS 克隆与压缩由文件系统上报的已分配大小体现。
- **包（Package）**：`.app`、`.framework`、`.photoslibrary` 等作为单个项目展示与导航，不会在界面中继续进入其内部目录（内部文件仍计入大小，并参与大文件 / 搜索）。
- **逻辑大小与已分配大小**：APFS 克隆、压缩、写时复制与稀疏文件会导致两者不同；界面默认展示已分配大小，检视器同时给出两者。
- **文件类型与时间筛选**：类型只按文件扩展名归类（大小写不敏感，无扩展名 / 点文件与未知扩展名进入「其他」），不解析文件内容或 UTI；包目录整体计入「应用与包」，因此其内部文件只出现在时间筛选与搜索 / 大文件中，不参与普通文件分类；修改时间不可用的条目不会匹配任何时间预设；时间筛选基于扫描时刻计算固定窗口，不提供自定义日期范围。
- **清理建议范围**：只覆盖固定白名单中的常见缓存、日志、旧下载与废纸篓，不做内容哈希 / 重复文件检测、自动删除、一键全清、自定义规则或清理历史；旧下载仅匹配大于 100 MB 且超过 180 天未修改的文件；应用缓存与开发工具缓存存在范围重叠，按原样展示各自匹配目录的大小；废纸篓不在应用内清空。
- **只读分析**：除用户明确确认的「移到废纸篓」外，应用不会修改磁盘上的任何文件。

## 参与贡献

欢迎提交 [Issue](https://github.com/isfangmk/disklens/issues) 与 Pull Request！开发环境、编码约定、测试要求与提交流程见 [CONTRIBUTING.md](CONTRIBUTING.md)；版本变化见 [CHANGELOG.md](CHANGELOG.md)。

## 许可证

本项目基于 [MIT License](LICENSE) 开源。
