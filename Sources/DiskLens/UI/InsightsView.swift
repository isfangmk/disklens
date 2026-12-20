import SwiftUI
import DiskLensKit

// MARK: - Category visuals

enum InsightCategoryStyle {
    static func symbol(for category: FileCategory) -> String {
        switch category {
        case .images: return "photo.fill"
        case .video: return "film.fill"
        case .audio: return "music.note"
        case .documents: return "doc.text.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .archives: return "archivebox.fill"
        case .diskImages: return "opticaldisc.fill"
        case .applications: return "square.grid.2x2.fill"
        case .other: return "doc.fill"
        }
    }

    static func rgb(for category: FileCategory) -> RGBColor {
        switch category {
        case .images: return RGBColor(0xF472B6)
        case .video: return RGBColor(0xA78BFA)
        case .audio: return RGBColor(0xFB923C)
        case .documents: return RGBColor(0x60A5FA)
        case .code: return RGBColor(0x22D3EE)
        case .archives: return RGBColor(0xFBBF24)
        case .diskImages: return RGBColor(0xFB7185)
        case .applications: return RGBColor(0x4ADE80)
        case .other: return RGBColor(0x94A3B8)
        }
    }
}

// MARK: - Insights page

struct InsightsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    @State private var hoveredID: Int?

    var body: some View {
        if let result = model.scanResult {
            VStack(spacing: 0) {
                controlRow
                Spacer().frame(height: 10)
                if model.insightsSection == .types {
                    typesContent(result: result)
                } else {
                    timeContent(result: result)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ChartEmptyState(symbol: "chart.bar.xaxis",
                            title: "暂无分析结果",
                            message: "请先扫描一个位置，再查看文件类型与修改时间统计。")
        }
    }

    // MARK: - Section switcher

    private var controlRow: some View {
        HStack(spacing: 12) {
            HStack(spacing: 2) {
                ForEach(InsightsSection.allCases) { section in
                    let selected = model.insightsSection == section
                    Button {
                        hoveredID = nil
                        withAnimation(.easeInOut(duration: 0.18)) {
                            model.insightsSection = section
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: section.symbol)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(selected ? theme.accent : theme.textTertiary)
                            Text(section.title)
                                .font(.dl(12, selected ? .semibold : .medium))
                                .foregroundColor(selected ? theme.textPrimary : theme.textSecondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selected ? theme.surfaceRaised : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(selected ? theme.border : Color.clear, lineWidth: 1)
                        )
                        .shadow(color: selected ? theme.shadow.opacity(0.45) : Color.clear,
                                radius: 4, x: 0, y: 2)
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(section == .types ? "按扩展名查看文件类型占比与各类型最大文件" : "按修改时间筛选文件")
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(theme.surfaceSunken)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 1)
            )

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(theme.accent)
                Text("仅使用扫描得到的名称、大小与修改时间，不读取文件内容")
                    .font(.dl(11, .regular))
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
            }
            .help("DiskLens 完全离线运行；分类与时间筛选只基于扫描元数据")
        }
        .frame(height: 32)
    }

    // MARK: - Type distribution

    private func activeCategory(_ stats: FileTypeStatistics) -> FileCategory? {
        if let selected = model.insightsCategory, stats.breakdown(for: selected) != nil {
            return selected
        }
        return stats.breakdowns.first?.category
    }

    @ViewBuilder
    private func typesContent(result: ScanResult) -> some View {
        let stats = model.fileTypeStatistics()
        if stats.isEmpty {
            ChartEmptyState(symbol: "square.grid.2x2",
                            title: "暂无可归类的文件",
                            message: "当前扫描范围内没有非空的文件或包。")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(theme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
        } else {
            VStack(spacing: 12) {
                typeSummary(stats)
                categoryGrid(stats)
                categoryDetail(stats)
            }
        }
    }

    private func typeSummary(_ stats: FileTypeStatistics) -> some View {
        let top = stats.breakdowns.first
        return HStack(spacing: 14) {
            HStack(spacing: 10) {
                IconTile(symbol: "square.grid.3x3.fill",
                         rgb: RGBColor(0x60A5FA),
                         size: 32, corner: 9, iconScale: 0.5)
                VStack(alignment: .leading, spacing: 1) {
                    Text("已归类占用")
                        .font(.dl(10, .bold))
                        .tracking(0.6)
                        .foregroundColor(theme.textTertiary)
                    Text(ByteFormat.string(stats.totalBytes))
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .leading, spacing: 5) {
                CategoryShareBar(breakdowns: stats.breakdowns,
                                 selected: activeCategory(stats),
                                 track: theme.track)
                    .frame(height: 9)
                    .help(stats.breakdowns.map {
                        "\($0.title) \(ByteFormat.string($0.bytes)) · \(PercentageFormat.string($0.share))"
                    }.joined(separator: "\n"))
                HStack(spacing: 5) {
                    if let top {
                        Text("最大类型 \(top.title) \(PercentageFormat.string(top.share))")
                            .font(.dl(10.5, .semibold))
                            .foregroundColor(theme.textSecondary)
                    }
                    Text("· 点击下方类型查看该类最大的文件")
                        .font(.dl(10.5, .regular))
                        .foregroundColor(theme.textTertiary)
                }
                .lineLimit(1)
            }
            .frame(minWidth: 180, maxWidth: 430, alignment: .leading)

            Spacer(minLength: 8)

            insightMetric("类型", "\(stats.breakdowns.count) 类")
            metricSeparator
            insightMetric("文件与包", "\(CountFormat.string(stats.totalItems)) 项")
        }
        .padding(.horizontal, 14)
        .frame(height: 60)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private func categoryGrid(_ stats: FileTypeStatistics) -> some View {
        let selected = activeCategory(stats)
        let columns = [GridItem(.adaptive(minimum: 208), spacing: 10, alignment: .top)]
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(stats.breakdowns) { breakdown in
                categoryCard(breakdown, selected: breakdown.category == selected)
            }
        }
    }

    private func categoryCard(_ breakdown: FileCategoryBreakdown, selected: Bool) -> some View {
        let rgb = InsightCategoryStyle.rgb(for: breakdown.category)
        return Button {
            hoveredID = nil
            model.insightsCategory = breakdown.category
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    IconTile(symbol: InsightCategoryStyle.symbol(for: breakdown.category),
                             rgb: rgb,
                             size: 22, corner: 6, iconScale: 0.5)
                    Text(breakdown.title)
                        .font(.dl(12, .semibold))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(PercentageFormat.string(breakdown.share))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(selected ? theme.accent : theme.textPrimary)
                        .lineLimit(1)
                }
                UsageBar(fraction: breakdown.share,
                         height: 4,
                         colors: [rgb.lightened(0.12).color, rgb.color],
                         track: theme.track)
                HStack(spacing: 4) {
                    Text(ByteFormat.string(breakdown.bytes))
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(CountFormat.string(breakdown.itemCount)) 项")
                        .font(.dl(10, .regular))
                        .foregroundColor(theme.textTertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 64)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? theme.accentSoft : theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? theme.accent.opacity(0.65) : theme.border,
                                  lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("\(breakdown.title) · \(ByteFormat.string(breakdown.bytes)) · \(PercentageFormat.string(breakdown.share)) · \(CountFormat.string(breakdown.itemCount)) 项")
    }

    @ViewBuilder
    private func categoryDetail(_ stats: FileTypeStatistics) -> some View {
        if let category = activeCategory(stats), let breakdown = stats.breakdown(for: category) {
            let top = breakdown.topItems
            let largest = max(top.first?.size ?? 1, 1)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    IconTile(symbol: InsightCategoryStyle.symbol(for: category),
                             rgb: InsightCategoryStyle.rgb(for: category),
                             size: 30, corner: 8, iconScale: 0.48)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(breakdown.title)
                                .font(.dl(14, .semibold))
                                .foregroundColor(theme.textPrimary)
                                .lineLimit(1)
                            PillLabel(text: "占全部 \(PercentageFormat.string(breakdown.share))",
                                      color: theme.accent)
                        }
                        Text(categoryDetailSubtitle(breakdown, shown: top.count))
                            .font(.dl(10.5, .regular))
                            .foregroundColor(theme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(ByteFormat.string(breakdown.bytes))
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(theme.textPrimary)
                            .lineLimit(1)
                        Text("该类合计占用")
                            .font(.dl(10, .regular))
                            .foregroundColor(theme.textTertiary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 56)
                Rectangle().fill(theme.divider).frame(height: 1)

                if top.isEmpty {
                    ChartEmptyState(symbol: "doc.text.magnifyingglass",
                                    title: "没有可显示的文件",
                                    message: "该类型下没有非空文件。")
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(top.enumerated()), id: \.element.id) { index, node in
                                LargeFileRow(rank: index + 1,
                                             node: node,
                                             relativeShare: Double(node.size) / Double(largest),
                                             totalShare: Double(node.size) / Double(max(breakdown.bytes, 1)),
                                             showModified: true,
                                             isSelected: model.selectedNodeID == node.id,
                                             isHovered: hoveredID == node.id,
                                             onHover: { inside in
                                                 if inside {
                                                     hoveredID = node.id
                                                 } else if hoveredID == node.id {
                                                     hoveredID = nil
                                                 }
                                             },
                                             onSelect: { model.select(node) },
                                             onLocate: { model.locate(node) },
                                             onReveal: { model.revealInFinder(node) },
                                             onDelete: { model.requestDelete(node) })
                                    .id(node.id)
                                    .contextMenu { insightContextMenu(node) }
                                if index < top.count - 1 {
                                    Rectangle()
                                        .fill(theme.divider.opacity(0.55))
                                        .frame(height: 1)
                                        .padding(.horizontal, 14)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 1)
            )
            .shadow(color: theme.shadow.opacity(0.5), radius: 12, x: 0, y: 5)
        }
    }

    private func categoryDetailSubtitle(_ breakdown: FileCategoryBreakdown, shown: Int) -> String {
        let count = CountFormat.string(breakdown.itemCount)
        if breakdown.itemCount > shown {
            return "\(count) 项 · 显示最大的 \(shown) 项"
        }
        return "\(count) 项 · 已全部列出"
    }

    // MARK: - Time filter

    private func timeSymbol(_ filter: FileTimeFilter) -> String {
        switch filter {
        case .recent7Days: return "clock.fill"
        case .recent30Days: return "calendar"
        case .olderThan180Days: return "hourglass"
        case .olderThanOneYear: return "clock.arrow.circlepath"
        case .largeAndOld: return "externaldrive.fill"
        }
    }

    private func shortDetail(_ filter: FileTimeFilter) -> String {
        switch filter {
        case .recent7Days: return "7 天内"
        case .recent30Days: return "30 天内"
        case .olderThan180Days: return "180 天未改"
        case .olderThanOneYear: return "365 天未改"
        case .largeAndOld: return ">100 MB · >1 年"
        }
    }

    @ViewBuilder
    private func timeContent(result: ScanResult) -> some View {
        let filter = model.insightsTimeFilter
        let filtered = model.fileTimeFilterResult(filter)
        VStack(spacing: 12) {
            filterStrip
            timeSummary(filtered)
            timeList(filtered)
        }
    }

    private var filterStrip: some View {
        HStack(spacing: 8) {
            ForEach(FileTimeFilter.allCases) { filter in
                let selected = model.insightsTimeFilter == filter
                Button {
                    hoveredID = nil
                    model.insightsTimeFilter = filter
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: timeSymbol(filter))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(selected ? theme.accent : theme.textTertiary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(filter.title)
                                .font(.dl(12, selected ? .semibold : .medium))
                                .foregroundColor(selected ? theme.textPrimary : theme.textSecondary)
                                .lineLimit(1)
                            Text(shortDetail(filter))
                                .font(.dl(9.5, .regular))
                                .foregroundColor(theme.textTertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(selected ? theme.accentSoft : theme.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(selected ? theme.accent.opacity(0.65) : theme.border,
                                          lineWidth: selected ? 1.4 : 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("\(filter.title)：\(filter.detail)")
            }
        }
    }

    private func timeSummary(_ filtered: FileTimeFilterResult) -> some View {
        HStack(spacing: 14) {
            HStack(spacing: 10) {
                IconTile(symbol: timeSymbol(filtered.filter),
                         rgb: RGBColor(0x60A5FA),
                         size: 32, corner: 9, iconScale: 0.5)
                VStack(alignment: .leading, spacing: 1) {
                    Text("匹配占用")
                        .font(.dl(10, .bold))
                        .tracking(0.6)
                        .foregroundColor(theme.textTertiary)
                    Text(ByteFormat.string(filtered.totalBytes))
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(filtered.filter.detail)
                    .font(.dl(12, .semibold))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                Text("按占用从大到小 · 共 \(CountFormat.string(filtered.totalCount)) 个匹配文件")
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            insightMetric("显示", filtered.isTruncated
                          ? "前 \(CountFormat.string(filtered.files.count)) 项"
                          : "全部 \(CountFormat.string(filtered.files.count)) 项")
        }
        .padding(.horizontal, 14)
        .frame(height: 60)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private func timeList(_ filtered: FileTimeFilterResult) -> some View {
        let files = filtered.files
        let largest = max(files.first?.size ?? 1, 1)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "list.number")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.violet)
                VStack(alignment: .leading, spacing: 1) {
                    Text(files.isEmpty ? "没有匹配的文件" : "最大的 \(files.count) 个匹配文件")
                        .font(.dl(12.5, .semibold))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                    Text(timeListSubtitle(filtered))
                        .font(.dl(10.5, .regular))
                        .foregroundColor(theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(timeListSubtitle(filtered))
                }
                Spacer(minLength: 8)
                if filtered.isTruncated {
                    PillLabel(text: "仅显示前 \(files.count) 项",
                              symbol: "line.3.horizontal.decrease",
                              color: theme.amber)
                } else if let first = files.first {
                    PillLabel(text: "最大 \(ByteFormat.string(first.size))",
                              symbol: "arrow.up.circle.fill",
                              color: theme.accent)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 54)
            Rectangle().fill(theme.divider).frame(height: 1)

            if files.isEmpty {
                ChartEmptyState(symbol: timeSymbol(filtered.filter),
                                title: "没有符合条件的文件",
                                message: "当前扫描范围内没有「\(filtered.filter.title)」的文件。")
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(files.enumerated()), id: \.element.id) { index, node in
                            LargeFileRow(rank: index + 1,
                                         node: node,
                                         relativeShare: Double(node.size) / Double(largest),
                                         totalShare: Double(node.size) / Double(max(filtered.totalBytes, 1)),
                                         showModified: true,
                                         isSelected: model.selectedNodeID == node.id,
                                         isHovered: hoveredID == node.id,
                                         onHover: { inside in
                                             if inside {
                                                 hoveredID = node.id
                                             } else if hoveredID == node.id {
                                                 hoveredID = nil
                                             }
                                         },
                                         onSelect: { model.select(node) },
                                         onLocate: { model.locate(node) },
                                         onReveal: { model.revealInFinder(node) },
                                         onDelete: { model.requestDelete(node) })
                                .id(node.id)
                                .contextMenu { insightContextMenu(node) }
                            if index < files.count - 1 {
                                Rectangle()
                                    .fill(theme.divider.opacity(0.55))
                                    .frame(height: 1)
                                    .padding(.horizontal, 14)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
        .shadow(color: theme.shadow.opacity(0.5), radius: 12, x: 0, y: 5)
    }

    private func timeListSubtitle(_ filtered: FileTimeFilterResult) -> String {
        guard let first = filtered.files.first else {
            return filtered.filter.detail
        }
        let share = Double(first.size) / Double(max(filtered.totalBytes, 1))
        return "按占用从大到小 · 最大占匹配 \(PercentageFormat.string(share))"
    }

    // MARK: - Shared row pieces

    @ViewBuilder
    private func insightContextMenu(_ node: FileNode) -> some View {
        Button {
            model.locate(node)
        } label: {
            Label("定位到所在文件夹", systemImage: "scope")
        }
        Button {
            model.revealInFinder(node)
        } label: {
            Label("在访达中显示", systemImage: "arrow.up.forward.square")
        }
        Button {
            model.copyPath(node)
        } label: {
            Label("复制路径", systemImage: "doc.on.doc")
        }
        Divider()
        Button(role: .destructive) {
            model.requestDelete(node)
        } label: {
            Label("移到废纸篓…", systemImage: "trash")
        }
        .disabled(node.isRoot || node.isMountPoint)
    }

    private func insightMetric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label)
                .font(.dl(9.5, .bold))
                .tracking(0.6)
                .foregroundColor(theme.textTertiary)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(theme.textPrimary)
                .lineLimit(1)
        }
    }

    private var metricSeparator: some View {
        Rectangle().fill(theme.divider).frame(width: 1, height: 24)
    }
}

// MARK: - Stacked share bar

/// One horizontal bar showing every category's share of the scanned bytes.
struct CategoryShareBar: View {
    let breakdowns: [FileCategoryBreakdown]
    let selected: FileCategory?
    let track: Color

    var body: some View {
        Canvas { context, size in
            let gap: CGFloat = 2
            let count = breakdowns.count
            let totalGap = gap * CGFloat(max(0, count - 1))
            let usable = max(0, size.width - totalGap)
            var x: CGFloat = 0
            for breakdown in breakdowns {
                let width = usable * CGFloat(min(1, max(0, breakdown.share)))
                if width > 0.1 {
                    let rect = CGRect(x: x, y: 0, width: width, height: size.height)
                    let path = Path(roundedRect: rect, cornerRadius: min(2.5, width / 2))
                    let opacity = selected == nil || selected == breakdown.category ? 1.0 : 0.4
                    let rgb = InsightCategoryStyle.rgb(for: breakdown.category)
                    context.fill(path, with: .color(rgb.color(opacity)))
                }
                x += width + gap
            }
        }
        .background(Capsule().fill(track))
    }
}
