# 更新日志

本项目的所有重要变更都记录在此文件中。

格式基于 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，
版本号遵循 [语义化版本](https://semver.org/lang/zh-CN/)。发布说明直接取自本文档对应版本的条目。

## [1.3.0] - 2026-12-20

### 新增

- **变化对比**：侧栏工作台在「文件洞察」与「清理建议」之间新增「变化对比」入口（`AppRoute.changes`），完成扫描后启用；总占用有变化时显示带符号差值徽标（无净变化但存在其他变化时显示「有变化」），否则显示已保存快照数。顶栏提供标题「变化对比」、副标题（`基准 → 当前 · 变化 ±X`）与「重新扫描」主按钮；切换宗卷时与其他分析页一致返回概览。`DiskLensKit` 新增 `ScanSnapshot.swift`（`ScanSnapshot`、`SnapshotCategory` / `SnapshotDirectory` / `SnapshotFile`、`SnapshotCategoryDelta` / `SnapshotFolderDelta` / `SnapshotFileDelta`、`SnapshotComparator`、`SnapshotStore`），只采集扫描结果中已有的元数据：总占用 / 逻辑大小、文件与目录计数、跳过计数、9 类文件类型占用与项目数、目录列表与最大文件列表。目录列表始终包含全部一级目录（上限不足时按占用取最大的一级目录），再用占用 ≥ 100 KB 的嵌套目录按占用从大到小填满，最多记录 5,000 个；最大文件列表最多记录 200 项；两个截断标记随快照保存。
- **变化对比页**：`ChangesView` 展示总占用变化、文件 / 目录数量变化、与基准快照的时间对照、按变化幅度排序的分类变化卡片、文件夹与最大文件的增长 / 减少卡片（各方向最多 5 项；仅单侧出现的条目标注为近似，悬停提示说明可能是新增、删除或跨过阈值）。页面顶部提供「自动保存快照」开关（默认开启，保存在 `UserDefaults` 的 `disklens.snapshots.enabled.v1`）、「保存当前快照」按钮、「本次已记录 / 本次未保存」状态与带确认弹窗的「清除快照」；关闭自动保存后仍可手动记录，重新开启时会立即补记当前未保存的扫描。无历史快照时显示首次记录引导（文案随开关状态变化）与本次扫描预览；两份快照来自不同根路径时给出不可比较提示。
- **快照存储**：快照以可读的 JSON（键排序、斜杠不转义、毫秒级 ISO-8601 时间戳，解码兼容无小数秒格式）保存在 `~/Library/Application Support/DiskLens/Snapshots`（由 `NSHomeDirectory()` 解析），每个标准化根路径最多保留最近 3 个；文件名携带根路径哈希与毫秒时间戳，裁剪旧快照时只按文件名排序、不重复解码正文，加载时只读取该根路径前缀的文件。损坏、不兼容或格式版本不符的文件会被忽略。保存与清除都不修改扫描结果或磁盘上的其他文件；清除只删除该根路径的快照文件，当前扫描保留在内存中。
- **扫描覆盖透明度**：`DiskLensKit` 新增 `ScanCoverage.swift`（`ScanCoverage`、`ScanCoverageReason`、`ScanCoverageSample`），只根据现有 `ScanResult.skippedCount` 与带读取错误标记的节点统计：`locatedCount` 为可定位的错误位置数，`unlocatedCount = max(0, skippedCount - locatedCount)`，`issueCount = max(skippedCount, locatedCount)`（两者合并去重估算）；按 `EACCES` / `EPERM`（没有访问权限）、`ENOENT`（项目已不存在）、`EIO`（读取失败）、`ENOMEM`（内存不足）与其他错误分类，示例路径按层级、路径排序（默认最多 20 条）。
- **覆盖横幅与详情**：概览页在存在当前扫描结果时显示覆盖横幅——没有跳过或错误时显示「覆盖完整」，否则显示「部分项目未能读取」、问题数量与原因摘要；「查看详情」弹出 `CoverageDetailView`，展示问题总数、可定位位置、引擎跳过计数、未保留具体位置数、原因分布与示例路径（可复制完整路径），并在存在问题时提供「打开系统设置」按钮跳转到「隐私与安全性 → 完全磁盘访问权限」。横幅与详情只读按 `dataVersion` 缓存的统计，随重新扫描或删除文件更新。
- **格式化与测试**：新增 `SignedByteFormat`（带符号字节差）、`SignedCountFormat`（带符号整数差）与 `DateFormat.timestamp`（今天 / 昨天 / 本年内日期 / 跨年日期）；新增 `Tests/DiskLensKitTests/ScanSnapshotTests.swift` 与独立测试「Scan snapshots」「Snapshot comparison」「Snapshot store」「Scan coverage」小节，覆盖快照采集范围与截断、一级目录优先、分类与排序、增删改与近似条目、根路径标记与极值钳制、JSON 往返 / 毫秒排序 / 保留策略 / 损坏与未来版本文件 / 单条与整根删除、覆盖分类 / 示例限制 / 去重公式，独立测试检查项增至 617 项。

### 变更

- `FileCategory` 支持 `Codable`，用于快照 JSON 持久化；`Formatting.swift` 新增带符号格式化，`DateFormat` 新增 `timestamp`。
- `LaunchOptions` 的 `DISKLENS_ROUTE` 新增 `changes`，`AppModel` 新增快照与覆盖状态（`snapshotsEnabled`、`snapshotHistory`、`currentSnapshot`、`snapshotComparison`、`isCurrentSnapshotSaved` 与按 `dataVersion` 缓存的 `scanCoverage()`），`SidebarView` / `TopBarView` / `RootView` 接入新路由；「清理建议」入口顺延为侧栏工作台第五项。
- 快照目录上限取 5,000，旧快照裁剪只依赖文件名、`AppModel` 合并当前快照时不重复读取磁盘：5,000 个目录的快照约 0.8 MB，Apple M2 实测保存约 56 ms、加载 3 份约 134 ms，避免全盘扫描完成后在主线程出现明显停顿。

## [1.2.0] - 2026-12-20

### 新增

- **文件洞察**：侧栏工作台新增「文件洞察」入口（`AppRoute.insights`，位于「空间分析」与「清理建议」之间），扫描完成后启用并显示已归类类型数徽标（如 `9 类`），无扫描结果时置灰。页面在「类型分布」与「时间筛选」之间切换；`AppModel` 按 `dataVersion` 缓存类型统计与时间筛选结果（时间筛选缓存 5 分钟），删除文件或重新扫描后徽标、顶栏副标题、统计与列表自动重算。
- **类型分布**：`DiskLensKit` 新增 `FileInsights.swift`（`FileCategory`、`FileTypeAnalyzer`、`FileTypeStatistics`），只使用扫描已有的名称与大小元数据，按扩展名归为 9 类固定分类：图像、视频、音频、文稿、代码与配置、压缩包、磁盘映像与安装包、应用与包、其他。包目录（`.app`、`.framework`、`.photoslibrary` 等）整体计入「应用与包」且不重复统计内部文件，普通目录、零字节与已移除节点不计入；分类按占用降序排列（并列按固定分类顺序），每类默认保留最大的 20 个文件。页面展示已归类占用与合计占比条、自适应分类卡片（占比、占用、项目数），以及选中类型详情（该类占用与最大文件列表，含修改时间、占比与操作按钮）。
- **时间筛选**：`FileTimeFilter` 与 `FileTimeQuery` 提供 5 个预设：最近 7 天、最近 30 天（均含下界 `>=`）、超过 180 天、超过 365 天（严格 `<`）以及「大且旧」（占用 > 100 MB 且超过 365 天未修改）。仅统计占用非零、具有修改时间的有效文件（包含包内文件，与搜索 / 大文件一致），按占用从大到小返回前 100 个并给出全部匹配的合计占用与文件数；截断与空态均有明确提示。
- **文件操作**：「文件洞察」的每个文件行提供定位到所在文件夹（跳转到「空间分析」列表并选中）、在访达中显示、移到废纸篓按钮，并支持右键菜单「复制路径」等操作；删除复用确认弹窗 → 系统废纸篓 → Toast 流程。
- **自动化与测试**：`DISKLENS_ROUTE` 新增 `insights`，并新增 `DISKLENS_INSIGHTS_SECTION`、`DISKLENS_INSIGHTS_CATEGORY`、`DISKLENS_INSIGHTS_FILTER` 启动选项；新增 `Tests/DiskLensKitTests/FileInsightsTests.swift` 与独立测试「File type statistics」「Time filters」「File insights (fixture)」小节，覆盖分类与包处理、排序与 Top-K 并列 / 截断规则、占比与空态、时间边界、移除后重算及真实 fixture 扫描，独立测试检查项增至 473 项。

### 变更

- 顶栏为「文件洞察」页提供标题「文件洞察」、副标题（扫描范围 · 已归类 N 项 · 最大类型与占比）与「重新扫描」主按钮；切换宗卷时从洞察页返回概览，与「空间分析」「清理建议」一致。
- 未新增任何磁盘扫描接口或网络能力：类型分布与时间筛选完全基于现有扫描结果中的名称、大小与修改时间，不读取文件内容。

## [1.1.0] - 2026-12-19

### 新增

- **清理建议**：侧栏工作台新增「清理建议」入口（`AppRoute.cleanup`）与合计可释放大小徽标，新增规则引擎 `CleanupAdvisor` 与清理建议页 `CleanupView`。规则采用固定的主目录路径白名单：Xcode DerivedData、Xcode DeviceSupport（iOS / watchOS / tvOS 合并为一条）、开发工具缓存（`~/.npm/_cacache`、Homebrew、pip、CocoaPods 合并为一条）、应用缓存（`~/Library/Caches`）、日志（`~/Library/Logs`）、旧下载（`~/Downloads` 中大于 100 MB 且超过 180 天未修改的前 20 个文件）与废纸篓（`~/.Trash`）。每条建议包含风险分级（可安全清理 / 清理前请确认 / 仅查看）、一句原因、命中位置（路径、大小、修改时间）与合计大小；缺失或大小为 0 的位置自动忽略，扫描范围不包含主目录时显示空态。
- **清理建议页**：顶部汇总条显示预计可释放大小、命中规则数与扫描范围；规则卡片中的「移到废纸篓…」复用现有的确认弹窗 → `NSWorkspace.recycle` → Toast 流程，删除完成后随数据版本自动重算并同步侧栏合计；废纸篓行只提供「打开废纸篓」，应用内不提供清空。规则只检查当前扫描结果中的节点，不读取文件内容、不调用新的磁盘接口、不联网。
- **修改时间采集**：`getattrlistbulk(2)` 的 `commonattr` 顺带请求 `ATTR_CMN_MODTIME`（不增加系统调用），按内核字段顺序解析到 `DLNode.modifiedAt`（Unix 秒，0 表示不可用）并透传为 `FileNode.modifiedAt: Date?`；扫描根目录的修改时间取自 `stat`。全盘扫描引擎耗时多轮实测 3.84–4.25 秒（墙钟 4.04–4.43 秒），仍保持在 4.3 秒以内。
- **时间视图**：「空间分析」列表视图新增可排序的「修改时间」列（当前年份显示 `M月d日`，其他年份显示 `yyyy-MM-dd`），点击表头在升序 / 降序间切换，与名称、大小、项目排序各自独立，默认仍按大小降序；列表列宽重新平衡以容纳新列。「大文件」视图新增「按大小 / 最久未修改」排序切换：数据源仍为当前面包屑文件夹（递归包含子文件夹）中最大的 100 个文件，切到「最久未修改」时按修改时间从旧到新展示并显示每行修改时间，表头副标题同步说明。
- **测试**：CI 与发布流水线新增 `swift test` 步骤，运行 `Tests/DiskLensKitTests` 中的 XCTest 套件；新增「清理建议」规则引擎的完整测试（路径命中、部分命中、风险与动作、100 MB / 180 天严格边界、前 20 限制、合并路径、缺失与 0 大小忽略、删除后重算、非主目录扫描空态）并在独立测试与 XCTest 两套套件中同步，独立测试检查项增至 351 项（基准运行另加 1 项）。

### 变更

- 搜索范围改为面包屑所在文件夹（递归包含子文件夹），不再总是搜索整个扫描结果；位于扫描根目录时仍等同于全局搜索。结果按占用从大到小排列，路径与占比均相对当前文件夹；ASCII 查询走 UTF-8 快速匹配，并用有界最小堆只保留前 120 项，全盘搜索保持在约 10–30 毫秒。
- 自动化环境变量 `DISKLENS_ROUTE` 支持 `overview`、`analyze` 与 `cleanup`，便于直接进入清理建议页。

### 修复

- 侧栏版本徽标不再硬编码为 `1.0`，改为读取应用包的 `CFBundleShortVersionString`（由 `VERSION` 文件生成并与 `v*` 标签一致），当前正确显示 `1.1.0`，后续发版会自动跟随版本号；构建脚本在打包后会校验 Info.plist 与 `VERSION` 一致。

## [1.0.0] - 2026-12-16

### 新增

- 原生 macOS 磁盘空间分析应用（macOS 13+，SwiftUI + AppKit），底层为基于 `getattrlistbulk(2)` 的 C11 并发扫描引擎。
- 分析视图：嵌套矩形树图、旭日图（4 层同心环与引导标签）、可排序列表，以及当前文件夹占用最大的 100 个文件。
- 概览仪表盘：宗卷实时容量环、扫描后的占用构成图例、快速位置、最近扫描与磁盘洞察。
- 全局搜索：在当前扫描结果中按名称检索并按占用从大到小排序，最多显示前 120 项。
- 检视器：占用与逻辑大小、占用最大的子项列表、在访达中显示、复制路径，以及带二次确认和可恢复提示的「移到废纸篓」。
- 支持拖放文件夹到窗口、文件夹选择器、面包屑导航、右键菜单与键盘快捷键。
- 深色、浅色、跟随系统三套外观，共享统一的语义化主题令牌。
- 程序化生成应用图标（`scripts/make_icon.sh`）。
- 仅依赖 Command Line Tools 的一键构建（`scripts/build_app.sh`，支持生成 DMG 与安装到 `/Applications`），以及独立测试套件（`scripts/test_kit.sh`）。
- 标签驱动的发布自动化（`.github/workflows/release.yml`）：推送 `v*` 标签后自动运行测试、构建并校验应用，发布 DMG、应用包 ZIP 与 `SHA256SUMS.txt`，并以本文档对应版本的中文条目作为发布说明。

### 变更

- 「大文件」视图改为按面包屑所在文件夹（递归包含子文件夹）统计，不再总是列出整个扫描结果；合计与每行占比均以当前文件夹为分母。位于扫描根目录时仍显示全盘前 100。

### 修复

- 切换到「大文件」视图不再卡顿数秒。Top-K 选取改用有界最小堆（先比已分配大小，再按本地化名称排序），不再收集并排序子树中的全部文件：全盘前 100 的耗时从约 7.8 秒降到约 12 毫秒。
- 左上角恢复显示标准的关闭 / 最小化 / 缩放三个窗口按钮。此前窗口被设为非不透明并使用透明背景，导致 AppKit 在渲染时丢弃了标题栏按钮。
- 移除检视器中「在访达中显示」旁重复的「复制路径」图标按钮；路径框内的复制按钮保留。

[1.3.0]: https://github.com/isfangmk/disklens/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/isfangmk/disklens/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/isfangmk/disklens/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/isfangmk/disklens/releases/tag/v1.0.0
