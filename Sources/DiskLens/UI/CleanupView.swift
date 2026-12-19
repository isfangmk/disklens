import SwiftUI
import DiskLensKit

struct CleanupView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        if let result = model.scanResult {
            let suggestions = model.cleanupSuggestions()
            VStack(spacing: 0) {
                summaryBar(result: result, suggestions: suggestions)
                Spacer().frame(height: 12)
                if suggestions.isEmpty {
                    emptyState
                } else {
                    ruleList(suggestions)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ChartEmptyState(symbol: "sparkles",
                            title: "暂无分析结果",
                            message: "请先扫描一个位置，再查看清理建议。")
        }
    }

    // MARK: - Summary

    private func summaryBar(result: ScanResult, suggestions: [CleanupSuggestion]) -> some View {
        let total = suggestions.reduce(UInt64(0)) { $0 + $1.totalSize }
        return HStack(spacing: 14) {
            HStack(spacing: 10) {
                IconTile(symbol: "sparkles",
                         rgb: RGBColor(0x6FF2CB),
                         size: 32, corner: 9, iconScale: 0.5)
                VStack(alignment: .leading, spacing: 1) {
                    Text("预计可释放")
                        .font(.dl(10, .bold))
                        .tracking(0.6)
                        .foregroundColor(theme.textTertiary)
                    Text(ByteFormat.string(total))
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            Spacer(minLength: 10)
            metric("命中规则", "\(suggestions.count) 条")
            metricSeparator
            scopeMetric(result: result)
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

    private func metric(_ label: String, _ value: String) -> some View {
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

    private func scopeMetric(result: ScanResult) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text("扫描范围")
                .font(.dl(9.5, .bold))
                .tracking(0.6)
                .foregroundColor(theme.textTertiary)
            HStack(spacing: 5) {
                Image(systemName: result.volumePath != nil ? "internaldrive.fill" : "folder.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(theme.textSecondary)
                Text(result.displayName)
                    .font(.dl(12.5, .semibold))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                Text(abbreviated(result.rootURL.path))
                    .font(.dl(11, .regular))
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(maxWidth: 340, alignment: .trailing)
        .help(result.rootURL.path)
    }

    private var metricSeparator: some View {
        Rectangle().fill(theme.divider).frame(width: 1, height: 24)
    }

    // MARK: - Empty state

    private var emptyState: some View {
        ChartEmptyState(symbol: "sparkles",
                        title: "暂无清理建议",
                        message: "当前扫描范围不包含可清理的常见位置，试试扫描个人目录或整块磁盘。")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 1)
            )
    }

    // MARK: - Suggestions

    private func ruleList(_ suggestions: [CleanupSuggestion]) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 12) {
                ForEach(suggestions) { suggestion in
                    ruleCard(suggestion)
                }
                privacyNote
            }
            .padding(.bottom, 4)
        }
    }

    private func ruleCard(_ suggestion: CleanupSuggestion) -> some View {
        VStack(spacing: 0) {
            ruleHeader(suggestion)
            Rectangle()
                .fill(theme.divider)
                .frame(height: 1)
            VStack(spacing: 0) {
                ForEach(Array(suggestion.matches.enumerated()), id: \.element.id) { index, match in
                    CleanupMatchRow(match: match,
                                    action: suggestion.action,
                                    onReveal: { model.revealInFinder($0) },
                                    onDelete: { model.requestDelete($0) },
                                    onOpenTrash: { model.openTrash() })
                    if index < suggestion.matches.count - 1 {
                        Rectangle()
                            .fill(theme.divider.opacity(0.55))
                            .frame(height: 1)
                            .padding(.horizontal, 14)
                    }
                }
            }
            .padding(.vertical, 4)
        }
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

    private func ruleHeader(_ suggestion: CleanupSuggestion) -> some View {
        HStack(alignment: .center, spacing: 12) {
            IconTile(symbol: ruleSymbol(suggestion.id),
                     rgb: ruleRGB(suggestion.id),
                     size: 34, corner: 10, iconScale: 0.48)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(suggestion.title)
                        .font(.dl(14.5, .semibold))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                    riskBadge(suggestion.risk)
                }
                Text(suggestion.reason)
                    .font(.dl(11.5, .regular))
                    .foregroundColor(theme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            VStack(alignment: .trailing, spacing: 2) {
                Text(ByteFormat.string(suggestion.totalSize))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                Text(suggestion.matches.count > 1
                     ? "合计 · \(suggestion.matches.count) 个位置"
                     : "合计占用")
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func riskBadge(_ risk: CleanupRisk) -> some View {
        switch risk {
        case .safe:
            PillLabel(text: "可安全清理", symbol: "checkmark.shield.fill", color: theme.green)
        case .review:
            PillLabel(text: "清理前请确认", symbol: "exclamationmark.triangle.fill", color: theme.amber)
        case .viewOnly:
            PillLabel(text: "仅查看", symbol: "eye.fill", color: theme.blue)
        }
    }

    private var privacyNote: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(theme.accent)
            Text("清理建议只依据扫描结果中的路径、大小与修改时间生成，不读取文件内容，也不联网。所有移除都需要二次确认并进入废纸篓；废纸篓不会在应用内清空。")
                .font(.dl(11, .regular))
                .foregroundColor(theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.surfaceSunken.opacity(theme.isDark ? 0.6 : 0.7))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private func ruleSymbol(_ id: String) -> String {
        switch id {
        case "xcode-derived-data": return "hammer.fill"
        case "xcode-device-support": return "iphone"
        case "dev-tool-caches": return "shippingbox.fill"
        case "app-caches": return "square.stack.3d.up.fill"
        case "logs": return "doc.text.fill"
        case "old-downloads": return "arrow.down.circle.fill"
        case "trash": return "trash.fill"
        default: return "sparkles"
        }
    }

    private func ruleRGB(_ id: String) -> RGBColor {
        switch id {
        case "xcode-derived-data": return RGBColor(0x60A5FA)
        case "xcode-device-support": return RGBColor(0xA78BFA)
        case "dev-tool-caches": return RGBColor(0x22D3EE)
        case "app-caches": return RGBColor(0xFBBF24)
        case "logs": return RGBColor(0xFB923C)
        case "old-downloads": return RGBColor(0x4ADE80)
        default: return RGBColor(0x94A3B8)
        }
    }

    private func abbreviated(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}

// MARK: - Match row

struct CleanupMatchRow: View {
    let match: CleanupMatch
    let action: CleanupAction
    let onReveal: (FileNode) -> Void
    let onDelete: (FileNode) -> Void
    let onOpenTrash: () -> Void

    @Environment(\.theme) private var theme
    @State private var hovering = false

    private var visual: FileVisual {
        FileVisuals.visual(for: match.node, theme: theme)
    }

    private var dateText: String {
        guard let date = match.modifiedAt else { return "—" }
        return DateFormat.shortDate(date)
    }

    private var dateHelp: String {
        guard let date = match.modifiedAt else { return "修改时间不可用" }
        return "修改于 \(DateFormat.shortDate(date)) · \(DateFormat.relative(date))"
    }

    private var deleteDisabled: Bool {
        match.node.isRoot || match.node.isMountPoint
    }

    private var displayPath: String {
        let path = match.path
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    var body: some View {
        HStack(spacing: 10) {
            IconTile(symbol: visual.symbol,
                     rgb: visual.tintRGB,
                     size: 30, corner: 8, iconScale: 0.46)

            VStack(alignment: .leading, spacing: 2) {
                Text(match.name)
                    .font(.dl(13, .semibold))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(displayPath)
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(match.path)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(dateText)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundColor(match.modifiedAt == nil ? theme.textTertiary : theme.textSecondary)
                .lineLimit(1)
                .frame(width: 92, alignment: .trailing)
                .help(dateHelp)

            Text(ByteFormat.string(match.size))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(theme.textPrimary)
                .lineLimit(1)
                .frame(width: 80, alignment: .trailing)

            HStack(spacing: 6) {
                ActionButton(title: "在访达中显示",
                             symbol: "arrow.up.forward.square",
                             style: .secondary,
                             compact: true) {
                    onReveal(match.node)
                }
                .help("在访达中显示")
                if action == .moveToTrash {
                    ActionButton(title: "移到废纸篓…",
                                 symbol: "trash",
                                 style: .danger,
                                 compact: true) {
                        if !deleteDisabled { onDelete(match.node) }
                    }
                    .disabled(deleteDisabled)
                    .opacity(deleteDisabled ? 0.45 : 1)
                    .help(deleteDisabled ? "扫描根目录或挂载点无法移除" : "移到废纸篓（会先确认）")
                } else {
                    ActionButton(title: "打开废纸篓",
                                 symbol: "trash.fill",
                                 style: .secondary,
                                 compact: true) {
                        onOpenTrash()
                    }
                    .help("在访达中打开废纸篓（应用内不会清空）")
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
        .background(
            theme.surfaceHover.opacity(hovering ? (theme.isDark ? 0.5 : 0.65) : 0)
        )
        .onHover { hovering = $0 }
    }
}
