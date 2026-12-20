import SwiftUI
import DiskLensKit

// MARK: - Changes page

struct ChangesView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        if let result = model.scanResult, let current = model.currentSnapshot {
            VStack(spacing: 0) {
                infoRow
                Spacer().frame(height: 10)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        if let comparison = model.snapshotComparison {
                            if comparison.isSameRoot {
                                VStack(alignment: .leading, spacing: 6) {
                                    comparisonSummary(comparison)
                                    if comparison.previous.skippedCount != comparison.current.skippedCount {
                                        skippedCountNote(comparison)
                                    }
                                }
                                categorySection(comparison)
                                HStack(alignment: .top, spacing: 12) {
                                    folderCard(comparison)
                                    fileCard(comparison)
                                }
                            } else {
                                notComparableCard
                            }
                        } else {
                            firstSnapshotState(result: result, current: current)
                        }
                        snapshotFootnote
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 18)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ChartEmptyState(symbol: "arrow.triangle.2.circlepath",
                            title: "暂无分析结果",
                            message: "请先扫描一个位置，再查看两次扫描之间的变化。")
        }
    }

    // MARK: - Passive info line

    private var infoLine: String {
        let retention = SnapshotStore.defaultRetentionLimit
        if model.snapshotHistory.isEmpty {
            return "快照自动保存 · 每个位置保留最近 \(retention) 个 · 不读取文件内容"
        }
        return "已自动保存 \(model.snapshotHistory.count) 个快照（最多保留 \(retention) 个）· 不读取文件内容"
    }

    private var infoRow: some View {
        HStack(spacing: 5) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(theme.accent)
            Text(infoLine)
                .font(.dl(11, .regular))
                .foregroundColor(theme.textTertiary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(height: 32)
        .help("快照在每次扫描后自动保存并自动保留最近 \(SnapshotStore.defaultRetentionLimit) 个，只记录占用、分类与路径元数据，不读取文件内容，也不离开本机")
    }

    // MARK: - Comparison summary

    private func deltaTint(_ delta: Int64) -> Color {
        if delta > 0 { return theme.orange }
        if delta < 0 { return theme.green }
        return theme.textTertiary
    }

    private func countTint(_ delta: Int) -> Color {
        if delta > 0 { return theme.orange }
        if delta < 0 { return theme.green }
        return theme.textPrimary
    }

    private func comparisonSummary(_ comparison: SnapshotComparison) -> some View {
        let delta = comparison.totalDelta
        let deltaColor = deltaTint(delta)
        let rgb = delta > 0 ? RGBColor(0xFB923C)
            : (delta < 0 ? RGBColor(0x4ADE80) : RGBColor(0x60A5FA))
        let symbol = delta > 0 ? "arrow.up.right.circle.fill"
            : (delta < 0 ? "arrow.down.right.circle.fill" : "equal.circle.fill")
        return HStack(spacing: 14) {
            HStack(spacing: 10) {
                IconTile(symbol: symbol, rgb: rgb, size: 34, corner: 9, iconScale: 0.52)
                VStack(alignment: .leading, spacing: 1) {
                    Text("总占用变化")
                        .font(.dl(10, .bold))
                        .tracking(0.6)
                        .foregroundColor(theme.textTertiary)
                    Text(SignedByteFormat.string(delta))
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(deltaColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("与 \(DateFormat.timestamp(comparison.previous.createdAt)) 的快照对比")
                        .font(.dl(12.5, .semibold))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                    if !comparison.hasChanges {
                        PillLabel(text: "无变化", color: theme.accent)
                    } else if !model.isCurrentSnapshotSaved {
                        PillLabel(text: "本次未保存", color: theme.amber)
                    }
                }
                Text("\(ByteFormat.string(comparison.previous.totalAllocated)) → \(ByteFormat.string(comparison.current.totalAllocated)) · 本次扫描 \(DateFormat.timestamp(comparison.current.createdAt))")
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 12) {
                summaryMetric("文件", SignedCountFormat.string(comparison.fileCountDelta),
                              tint: countTint(comparison.fileCountDelta))
                Rectangle().fill(theme.divider).frame(width: 1, height: 26)
                summaryMetric("目录", SignedCountFormat.string(comparison.directoryCountDelta),
                              tint: countTint(comparison.directoryCountDelta))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 70)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    /// Explains a difference in skipped items between the two snapshots so a
    /// change in scan coverage is not mistaken for files growing or shrinking.
    private func skippedCountNote(_ comparison: SnapshotComparison) -> some View {
        let previous = comparison.previous.skippedCount
        let current = comparison.current.skippedCount
        let moreComplete = current < previous
        let tint = moreComplete ? theme.blue : theme.amber
        let symbol = moreComplete ? "info.circle.fill" : "exclamationmark.triangle.fill"
        let text = moreComplete
            ? "跳过项 \(CountFormat.string(previous)) → \(CountFormat.string(current))：本次扫描覆盖更完整，占用增量可能包含上次未能读取的内容。"
            : "跳过项 \(CountFormat.string(previous)) → \(CountFormat.string(current))：本次扫描跳过更多项目，占用可能被低估，差值仅供参考。"
        return HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(tint)
            Text(text)
                .font(.dl(10.5, .regular))
                .foregroundColor(theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(theme.isDark ? 0.10 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 1)
        )
        .help(text)
    }

    private func summaryMetric(_ label: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label)
                .font(.dl(9.5, .bold))
                .tracking(0.6)
                .foregroundColor(theme.textTertiary)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(tint)
                .lineLimit(1)
        }
    }

    // MARK: - Categories

    private func categorySection(_ comparison: SnapshotComparison) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("分类变化")
                    .font(.dl(13.5, .bold))
                    .foregroundColor(theme.textPrimary)
                Text("有占用的分类按变化幅度排序")
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textTertiary)
                Spacer(minLength: 0)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8, alignment: .top)], spacing: 8) {
                ForEach(comparison.categoryDeltas) { delta in
                    categoryTile(delta)
                }
            }
        }
    }

    private func categoryTile(_ delta: SnapshotCategoryDelta) -> some View {
        HStack(spacing: 8) {
            IconTile(symbol: InsightCategoryStyle.symbol(for: delta.category),
                     rgb: InsightCategoryStyle.rgb(for: delta.category),
                     size: 26, corner: 7, iconScale: 0.5)
            VStack(alignment: .leading, spacing: 1) {
                Text(delta.title)
                    .font(.dl(11.5, .semibold))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                Text("\(ByteFormat.string(delta.previousBytes)) → \(ByteFormat.string(delta.currentBytes))")
                    .font(.system(size: 9.5, weight: .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 4)
            Text(SignedByteFormat.string(delta.delta))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(deltaTint(delta.delta))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 10)
        .frame(height: 54)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
        .help("\(delta.title)：\(ByteFormat.string(delta.previousBytes)) → \(ByteFormat.string(delta.currentBytes))（\(SignedByteFormat.string(delta.delta))）")
    }

    // MARK: - Folders and files

    private func folderCard(_ comparison: SnapshotComparison) -> some View {
        SnapshotDiffCard(title: "文件夹变化",
                         symbol: "folder.fill",
                         rgb: RGBColor(0x60A5FA),
                         increases: comparison.folderIncreases,
                         decreases: comparison.folderDecreases,
                         increaseTitle: "增长",
                         decreaseTitle: "减少",
                         emptyText: "这两个快照之间没有文件夹变化",
                         rowContent: { SnapshotFolderDiffRow(delta: $0) })
    }

    private func fileCard(_ comparison: SnapshotComparison) -> some View {
        SnapshotDiffCard(title: "大文件变化",
                         symbol: "doc.fill",
                         rgb: RGBColor(0xA78BFA),
                         increases: comparison.fileIncreases,
                         decreases: comparison.fileDecreases,
                         increaseTitle: "增长",
                         decreaseTitle: "减少",
                         emptyText: "这两个快照之间没有大文件变化",
                         rowContent: { SnapshotFileDiffRow(delta: $0) })
    }

    private var notComparableCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.amber)
            Text("这两个快照来自不同的扫描位置，无法直接比较。")
                .font(.dl(12.5, .medium))
                .foregroundColor(theme.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    // MARK: - First snapshot state

    private func firstSnapshotState(result: ScanResult, current: ScanSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(symbol: model.isCurrentSnapshotSaved ? "camera.fill" : "camera.badge.ellipsis",
                         rgb: RGBColor(0x60A5FA),
                         size: 42, corner: 12, iconScale: 0.46)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.isCurrentSnapshotSaved ? "已记录首个快照" : "还没有可对比的快照")
                        .font(.dl(17, .bold))
                        .foregroundColor(theme.textPrimary)
                    Text(firstSnapshotMessage(result: result))
                        .font(.dl(12, .regular))
                        .foregroundColor(theme.textSecondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if !model.isCurrentSnapshotSaved {
                    PillLabel(text: "本次未保存",
                              symbol: "clock.fill",
                              color: theme.amber)
                        .help("本次快照写入失败；重新扫描时会自动重试")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 1)
            )

            currentSnapshotPreview(current)
        }
    }

    private func firstSnapshotMessage(result: ScanResult) -> String {
        if model.isCurrentSnapshotSaved {
            return "下次重新扫描「\(result.displayName)」后，这里会显示总占用、分类、文件夹与最大文件的变化。"
        }
        return "本次快照未能保存；重新扫描「\(result.displayName)」时会自动重试。"
    }

    private func currentSnapshotPreview(_ snapshot: ScanSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("本次扫描快照")
                    .font(.dl(13.5, .bold))
                    .foregroundColor(theme.textPrimary)
                Text(DateFormat.timestamp(snapshot.createdAt))
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textTertiary)
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                previewMetric("总占用", ByteFormat.string(snapshot.totalAllocated), theme.accent)
                previewMetric("文件", CountFormat.string(snapshot.fileCount), theme.textPrimary)
                previewMetric("目录", CountFormat.string(snapshot.directoryCount), theme.textPrimary)
                previewMetric("跳过", CountFormat.string(snapshot.skippedCount),
                              snapshot.skippedCount > 0 ? theme.amber : theme.textSecondary)
            }
            if snapshot.categories.isEmpty {
                Text("当前扫描没有占用空间的可归类项目。")
                    .font(.dl(11.5, .regular))
                    .foregroundColor(theme.textTertiary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8, alignment: .top)], spacing: 8) {
                    ForEach(snapshot.categories) { category in
                        HStack(spacing: 8) {
                            IconTile(symbol: InsightCategoryStyle.symbol(for: category.category),
                                     rgb: InsightCategoryStyle.rgb(for: category.category),
                                     size: 26, corner: 7, iconScale: 0.5)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(category.category.title)
                                    .font(.dl(11.5, .semibold))
                                    .foregroundColor(theme.textPrimary)
                                    .lineLimit(1)
                                Text("\(CountFormat.string(category.itemCount)) 项")
                                    .font(.dl(9.5, .regular))
                                    .foregroundColor(theme.textTertiary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(ByteFormat.string(category.bytes))
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(theme.textSecondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(theme.surfaceSunken.opacity(0.7))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(theme.border.opacity(0.8), lineWidth: 1)
                        )
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private func previewMetric(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.dl(9.5, .bold))
                .tracking(0.6)
                .foregroundColor(theme.textTertiary)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(theme.surfaceSunken.opacity(0.7))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private var snapshotFootnote: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "info.circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(theme.textTertiary)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("目录比较一级目录与占用 ≥ \(ByteFormat.string(ScanSnapshot.defaultDirectoryMinimumSize)) 的目录（最多记录 \(CountFormat.string(ScanSnapshot.defaultDirectoryLimit)) 个）；文件只记录最大的 \(CountFormat.string(ScanSnapshot.defaultLargestFileLimit)) 项。单侧出现的条目可能是新增、删除或跨过阈值。")
                Text("快照在扫描完成时记录，不读取文件内容；每个位置保留最近 \(SnapshotStore.defaultRetentionLimit) 个快照。删除或移动文件后请重新扫描以更新对比。")
            }
            .font(.dl(10.5, .regular))
            .foregroundColor(theme.textTertiary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Diff card

struct SnapshotDiffCard<Item: Identifiable, Row: View>: View {
    let title: String
    let symbol: String
    let rgb: RGBColor
    let increases: [Item]
    let decreases: [Item]
    let increaseTitle: String
    let decreaseTitle: String
    let emptyText: String
    private let rowContent: (Item) -> Row

    @Environment(\.theme) private var theme

    init(title: String,
         symbol: String,
         rgb: RGBColor,
         increases: [Item],
         decreases: [Item],
         increaseTitle: String,
         decreaseTitle: String,
         emptyText: String,
         @ViewBuilder rowContent: @escaping (Item) -> Row) {
        self.title = title
        self.symbol = symbol
        self.rgb = rgb
        self.increases = increases
        self.decreases = decreases
        self.increaseTitle = increaseTitle
        self.decreaseTitle = decreaseTitle
        self.emptyText = emptyText
        self.rowContent = rowContent
    }

    private var changeCount: Int { increases.count + decreases.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                IconTile(symbol: symbol, rgb: rgb, size: 26, corner: 7, iconScale: 0.48)
                Text(title)
                    .font(.dl(13, .semibold))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if changeCount > 0 {
                    Text("\(changeCount) 项变化")
                        .font(.dl(10.5, .regular))
                        .foregroundColor(theme.textTertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 46)

            Rectangle().fill(theme.divider).frame(height: 1)

            if changeCount == 0 {
                VStack(spacing: 7) {
                    Image(systemName: "equal.circle")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundColor(theme.textTertiary)
                    Text(emptyText)
                        .font(.dl(11.5, .regular))
                        .foregroundColor(theme.textTertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 150)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    sectionHeader(increaseTitle, symbol: "arrow.up.right", color: theme.orange,
                                  count: increases.count)
                    if increases.isEmpty {
                        emptyDirectionLine("没有\(increaseTitle)的项目")
                    } else {
                        ForEach(increases) { rowContent($0) }
                    }
                    Rectangle()
                        .fill(theme.divider.opacity(0.6))
                        .frame(height: 1)
                        .padding(.horizontal, 12)
                    sectionHeader(decreaseTitle, symbol: "arrow.down.right", color: theme.green,
                                  count: decreases.count)
                    if decreases.isEmpty {
                        emptyDirectionLine("没有\(decreaseTitle)的项目")
                    } else {
                        ForEach(decreases) { rowContent($0) }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private func sectionHeader(_ title: String, symbol: String, color: Color, count: Int) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(color)
            Text(title)
                .font(.dl(10.5, .bold))
                .foregroundColor(color)
            Text("\(count)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(color.opacity(0.85))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 24)
    }

    private func emptyDirectionLine(_ text: String) -> some View {
        Text(text)
            .font(.dl(10.5, .regular))
            .foregroundColor(theme.textTertiary)
            .padding(.horizontal, 12)
            .frame(height: 28, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Diff rows

struct SnapshotFolderDiffRow: View {
    let delta: SnapshotFolderDelta
    @Environment(\.theme) private var theme

    private var subtitle: String {
        if delta.isAdded {
            return "仅本次出现 · 现 \(ByteFormat.string(delta.currentSize ?? 0))"
        }
        if delta.isRemoved {
            return "仅基准出现 · 原 \(ByteFormat.string(delta.previousSize ?? 0))"
        }
        return "\(ByteFormat.string(delta.previousSize ?? 0)) → \(ByteFormat.string(delta.currentSize ?? 0))"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(theme.textTertiary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(delta.path)
                    .font(.dl(11.5, .medium))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(.system(size: 9.5, weight: .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(SignedByteFormat.string(delta.delta))
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(delta.delta > 0 ? theme.orange : theme.green)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .help(folderHelp)
    }

    private var folderHelp: String {
        var text = "\(delta.path) · 较基准 \(SignedByteFormat.string(delta.delta))"
        if delta.isAdded {
            text += " · 仅本次快照记录（可能是新增，或占用跨过 \(ByteFormat.string(ScanSnapshot.defaultDirectoryMinimumSize)) 记录阈值）"
        } else if delta.isRemoved {
            text += " · 仅基准快照记录（可能是已删除、移出扫描范围，或低于记录阈值）"
        } else {
            text += " · \(ByteFormat.string(delta.previousSize ?? 0)) → \(ByteFormat.string(delta.currentSize ?? 0))"
        }
        return text
    }
}

struct SnapshotFileDiffRow: View {
    let delta: SnapshotFileDelta
    @Environment(\.theme) private var theme

    private var subtitle: String {
        if delta.isAdded {
            return "仅本次出现 · \(ByteFormat.string(delta.currentSize ?? 0))"
        }
        if delta.isRemoved {
            return "仅基准出现 · 原 \(ByteFormat.string(delta.previousSize ?? 0))"
        }
        return "\(ByteFormat.string(delta.previousSize ?? 0)) → \(ByteFormat.string(delta.currentSize ?? 0))"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(theme.textTertiary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(delta.path)
                    .font(.dl(11.5, .medium))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(.system(size: 9.5, weight: .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(SignedByteFormat.string(delta.delta))
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(delta.delta > 0 ? theme.orange : theme.green)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .help(fileHelp)
    }

    private var fileHelp: String {
        var text = "\(delta.path) · 较基准 \(SignedByteFormat.string(delta.delta))"
        let fileLimit = CountFormat.string(ScanSnapshot.defaultLargestFileLimit)
        if delta.isAdded {
            text += " · 仅出现在本次快照的前 \(fileLimit) 大文件列表（可能是新增、超过大小阈值，或未进入基准列表）"
        } else if delta.isRemoved {
            text += " · 仅出现在基准快照的前 \(fileLimit) 大文件列表（可能是已删除、移出扫描范围，或未进入本次列表）"
        }
        if let modifiedAt = delta.modifiedAt {
            text += " · 修改于 \(DateFormat.shortDate(modifiedAt))"
        }
        return text
    }
}
