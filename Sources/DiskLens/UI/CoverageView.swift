import SwiftUI
import DiskLensKit

// MARK: - Overview coverage banner

struct CoverageBanner: View {
    let result: ScanResult
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    @State private var showDetails = false

    var body: some View {
        let coverage = model.scanCoverage()
        Group {
            if coverage.isComplete {
                completeBanner
            } else {
                issueBanner(coverage)
            }
        }
        .sheet(isPresented: $showDetails) {
            CoverageDetailView(coverage: coverage, displayName: result.displayName)
                .environmentObject(model)
                .environment(\.theme, theme)
        }
    }

    private var completeBanner: some View {
        HStack(spacing: 9) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.green)
            Text("覆盖完整")
                .font(.dl(12, .semibold))
                .foregroundColor(theme.textPrimary)
            Text("本次扫描没有跳过任何项目")
                .font(.dl(11.5, .regular))
                .foregroundColor(theme.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
        .help("扫描结果包含全部可访问的项目，没有读取错误或被跳过的条目")
    }

    private func issueBanner(_ coverage: ScanCoverage) -> some View {
        HStack(spacing: 10) {
            IconTile(symbol: "exclamationmark.triangle.fill",
                     rgb: RGBColor(0xFBBF24),
                     size: 30, corner: 8, iconScale: 0.48)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("部分项目未能读取")
                        .font(.dl(12.5, .semibold))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                    PillLabel(text: "\(CountFormat.string(coverage.issueCount)) 项", color: theme.amber)
                }
                Text(issueSubtitle(coverage))
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textSecondary)
                    .lineLimit(1)
                    .help(issueSubtitle(coverage))
            }
            Spacer(minLength: 8)
            ActionButton(title: "查看详情", symbol: "info.circle", style: .secondary, compact: true) {
                showDetails = true
            }
            .help("查看跳过的数量、原因与示例路径")
        }
        .padding(.horizontal, 14)
        .frame(height: 56)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.amber.opacity(theme.isDark ? 0.09 : 0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.amber.opacity(0.34), lineWidth: 1)
        )
    }

    private func issueSubtitle(_ coverage: ScanCoverage) -> String {
        var text = "跳过或未完整读取 \(CountFormat.string(coverage.issueCount)) 项"
        if coverage.locatedCount > 0 {
            let reasons = CoverageStyle.reasonParts(coverage)
            if !reasons.isEmpty {
                text += " · 可定位 \(coverage.locatedCount) 处（\(reasons)）"
            }
        }
        if coverage.unlocatedCount > 0 {
            text += " · 另有 \(CountFormat.string(coverage.unlocatedCount)) 项未保留具体路径"
        }
        if coverage.permissionDeniedCount > 0 {
            text += " · 可在系统设置开启完全磁盘访问权限"
        }
        return text
    }
}

// MARK: - Coverage detail sheet

struct CoverageDetailView: View {
    let coverage: ScanCoverage
    let displayName: String
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var copiedSampleID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(theme.divider).frame(height: 1)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    summaryTiles
                    explanation
                    reasonCard
                    samplesCard
                    if !coverage.isComplete {
                        fullDiskAccessCard
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 660, height: 560)
        .background(theme.background)
    }

    private var header: some View {
        HStack(spacing: 11) {
            IconTile(symbol: coverage.isComplete ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                     rgb: coverage.isComplete ? RGBColor(0x4ADE80) : RGBColor(0xFBBF24),
                     size: 34, corner: 9, iconScale: 0.5)
            VStack(alignment: .leading, spacing: 2) {
                Text("扫描覆盖详情")
                    .font(.dl(16, .bold))
                    .foregroundColor(theme.textPrimary)
                Text("\(displayName) · 仅根据本次扫描已收集的元数据统计")
                    .font(.dl(11, .regular))
                    .foregroundColor(theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            ActionButton(title: "关闭", symbol: "xmark", style: .secondary, compact: true) {
                dismiss()
            }
            .help("关闭覆盖详情")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var summaryTiles: some View {
        HStack(spacing: 10) {
            metricTile("问题总数", CountFormat.string(coverage.issueCount),
                       tint: coverage.isComplete ? theme.green : theme.amber)
            metricTile("可定位位置", CountFormat.string(coverage.locatedCount), tint: theme.textPrimary)
            metricTile("引擎跳过计数", CountFormat.string(coverage.skippedCount), tint: theme.textSecondary)
            metricTile("未保留具体位置", CountFormat.string(coverage.unlocatedCount),
                       tint: coverage.unlocatedCount > 0 ? theme.amber : theme.textSecondary)
        }
    }

    private func metricTile(_ label: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.dl(9.5, .bold))
                .tracking(0.4)
                .foregroundColor(theme.textTertiary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private var explanation: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "info.circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(theme.textTertiary)
                .padding(.top, 1)
            Text(coverage.unlocatedCount > 0
                 ? "扫描引擎会统计所有跳过条目，但只有已创建节点并标记错误的目录才能给出路径与原因。未保留具体位置的条目无法列出路径；问题总数按扫描引擎跳过计数与已定位错误两者合并去重估算。"
                 : "扫描引擎跳过计数与错误标记节点可能重叠。只有带有错误标记的位置才能给出路径与原因；问题总数按两者合并去重估算。")
                .font(.dl(10.5, .regular))
                .foregroundColor(theme.textTertiary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var reasonCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("原因分布")
                    .font(.dl(13, .bold))
                    .foregroundColor(theme.textPrimary)
                Text("仅统计可定位项目")
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textTertiary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            Rectangle().fill(theme.divider).frame(height: 1)
            if coverage.locatedCount == 0 {
                Text("没有可定位的读取错误，可能是扫描引擎在创建节点前跳过了条目。")
                    .font(.dl(11.5, .regular))
                    .foregroundColor(theme.textTertiary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    ForEach(CoverageStyle.reasons, id: \.reason) { entry in
                        let count = CoverageStyle.count(for: entry.reason, in: coverage)
                        if count > 0 {
                            reasonRow(entry, count: count)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private func reasonRow(_ entry: CoverageStyle.Entry, count: Int) -> some View {
        HStack(spacing: 9) {
            IconTile(symbol: entry.symbol, rgb: entry.rgb, size: 24, corner: 7, iconScale: 0.5)
            Text(entry.reason.title)
                .font(.dl(12, .medium))
                .foregroundColor(theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            UsageBar(fraction: coverage.locatedCount > 0 ? Double(count) / Double(coverage.locatedCount) : 0,
                     height: 5,
                     colors: [entry.rgb.lightened(0.12).color, entry.rgb.color],
                     track: theme.track)
                .frame(width: 120)
            Text("\(CountFormat.string(count)) 项")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(theme.textSecondary)
                .frame(width: 54, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
    }

    private var samplesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("示例路径")
                    .font(.dl(13, .bold))
                    .foregroundColor(theme.textPrimary)
                Text(coverage.locatedCount > 0
                     ? "显示 \(coverage.samples.count) / \(CountFormat.string(coverage.locatedCount)) 个"
                     : "没有可定位的路径")
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textTertiary)
                Spacer(minLength: 0)
                if coverage.locatedCount > coverage.samples.count {
                    PillLabel(text: "最多显示 \(coverage.sampleLimit) 条", color: theme.textSecondary)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            Rectangle().fill(theme.divider).frame(height: 1)
            if coverage.samples.isEmpty {
                Text("没有可显示的示例路径。")
                    .font(.dl(11.5, .regular))
                    .foregroundColor(theme.textTertiary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(coverage.samples.enumerated()), id: \.element.id) { index, sample in
                        sampleRow(sample)
                        if index < coverage.samples.count - 1 {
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
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private func sampleRow(_ sample: ScanCoverageSample) -> some View {
        let style = CoverageStyle.entry(for: sample.reason)
        return HStack(spacing: 9) {
            Image(systemName: sample.isDirectory ? "folder.fill" : "doc.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(style.rgb.color)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(sample.relativePath.isEmpty ? sample.path : sample.relativePath)
                    .font(.dl(11.5, .medium))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(sample.path)
                Text("\(sample.reason.title) · 错误码 \(sample.errorCode)")
                    .font(.system(size: 9.5, weight: .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            IconButton(symbol: copiedSampleID == sample.id ? "checkmark" : "doc.on.doc",
                       size: 24,
                       iconSize: 10,
                       tint: copiedSampleID == sample.id ? theme.accent : nil,
                       help: "复制完整路径") {
                model.copyText(sample.path, toast: "")
                withAnimation(.easeOut(duration: 0.15)) {
                    copiedSampleID = sample.id
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                    if copiedSampleID == sample.id {
                        copiedSampleID = nil
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
    }

    private var fullDiskAccessCard: some View {
        HStack(alignment: .top, spacing: 10) {
            IconTile(symbol: "lock.shield.fill", rgb: RGBColor(0x60A5FA),
                     size: 28, corner: 8, iconScale: 0.48)
            VStack(alignment: .leading, spacing: 3) {
                Text("读取受系统保护的位置？")
                    .font(.dl(12.5, .semibold))
                    .foregroundColor(theme.textPrimary)
                Text("如果跳过的内容位于受保护目录，可在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」中允许 DiskLens，然后重新扫描。DiskLens 仍然只读取名称、大小与修改时间等元数据，不会读取文件内容。")
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            ActionButton(title: "打开系统设置", symbol: "gearshape.fill", style: .secondary, compact: true) {
                model.openFullDiskAccessSettings()
            }
            .help("打开「隐私与安全性 → 完全磁盘访问权限」")
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.blue.opacity(theme.isDark ? 0.10 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.blue.opacity(0.28), lineWidth: 1)
        )
    }
}

// MARK: - Coverage visuals

enum CoverageStyle {
    struct Entry {
        let reason: ScanCoverageReason
        let symbol: String
        let rgb: RGBColor
    }

    static let reasons: [Entry] = [
        Entry(reason: .permissionDenied, symbol: "lock.fill", rgb: RGBColor(0xFB7185)),
        Entry(reason: .notFound, symbol: "questionmark.circle.fill", rgb: RGBColor(0x94A3B8)),
        Entry(reason: .inputOutput, symbol: "externaldrive.fill", rgb: RGBColor(0xFB923C)),
        Entry(reason: .outOfMemory, symbol: "memorychip", rgb: RGBColor(0xA78BFA)),
        Entry(reason: .other, symbol: "exclamationmark.circle.fill", rgb: RGBColor(0xFBBF24))
    ]

    static func entry(for reason: ScanCoverageReason) -> Entry {
        reasons.first(where: { $0.reason == reason })
            ?? Entry(reason: .other, symbol: "exclamationmark.circle.fill", rgb: RGBColor(0xFBBF24))
    }

    static func count(for reason: ScanCoverageReason, in coverage: ScanCoverage) -> Int {
        switch reason {
        case .permissionDenied: return coverage.permissionDeniedCount
        case .notFound: return coverage.notFoundCount
        case .inputOutput: return coverage.inputOutputCount
        case .outOfMemory: return coverage.outOfMemoryCount
        case .other: return coverage.otherCount
        }
    }

    static func reasonParts(_ coverage: ScanCoverage) -> String {
        reasons.compactMap { entry -> String? in
            let value = count(for: entry.reason, in: coverage)
            guard value > 0 else { return nil }
            return "\(entry.reason.title) \(value)"
        }.joined(separator: "、")
    }
}
