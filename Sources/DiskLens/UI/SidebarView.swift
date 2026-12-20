import SwiftUI
import DiskLensKit

struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brandBlock
            workspaceBlock
            Spacer().frame(height: 18)
            devicesBlock
            Spacer().frame(height: 18)
            quickBlock
            Spacer(minLength: 10)
            privacyCard
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
        }
        .frame(width: 252, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(theme.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle().fill(theme.divider).frame(width: 1)
        }
    }

    private func navigate(_ route: AppRoute) {
        if route == .analyze && model.scanResult == nil && !model.isScanning { return }
        if (route == .insights || route == .changes || route == .cleanup) && model.scanResult == nil { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            model.route = route
        }
    }

    private var brandBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 44)
            brandRow
                .padding(.horizontal, 18)
            Spacer().frame(height: 22)
        }
    }

    private var workspaceBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionTitle(title: "工作台")
                .padding(.horizontal, 8)
            VStack(spacing: 4) {
                SidebarNavItem(title: "概览",
                               symbol: "square.grid.2x2.fill",
                               isActive: model.route == .overview,
                               action: { navigate(.overview) })
                SidebarNavItem(title: "空间分析",
                               symbol: "chart.pie.fill",
                               isActive: model.route == .analyze,
                               isDisabled: model.scanResult == nil && !model.isScanning,
                               isBusy: model.isScanning,
                               badge: model.isScanning ? "扫描中" : model.scanResult.map { ByteFormat.string($0.totalAllocated) },
                               action: { navigate(.analyze) })
                SidebarNavItem(title: "文件洞察",
                               symbol: "chart.bar.xaxis",
                               isActive: model.route == .insights,
                               isDisabled: model.scanResult == nil,
                               isBusy: model.isScanning && model.scanResult != nil,
                               badge: insightsBadge,
                               action: { navigate(.insights) })
                SidebarNavItem(title: "变化对比",
                               symbol: "arrow.triangle.2.circlepath",
                               isActive: model.route == .changes,
                               isDisabled: model.scanResult == nil,
                               isBusy: model.isScanning && model.scanResult != nil,
                               badge: changesBadge,
                               action: { navigate(.changes) })
                SidebarNavItem(title: "清理建议",
                               symbol: "sparkles",
                               isActive: model.route == .cleanup,
                               isDisabled: model.scanResult == nil,
                               isBusy: model.isScanning && model.scanResult != nil,
                               badge: cleanupBadge,
                               action: { navigate(.cleanup) })
            }
            .padding(.horizontal, 12)
        }
    }

    private var insightsBadge: String? {
        guard model.scanResult != nil else { return nil }
        let stats = model.fileTypeStatistics()
        return stats.isEmpty ? nil : "\(stats.breakdowns.count) 类"
    }

    private var changesBadge: String? {
        guard model.scanResult != nil else { return nil }
        if let comparison = model.snapshotComparison, comparison.hasChanges {
            return comparison.totalDelta == 0 ? "有变化" : SignedByteFormat.string(comparison.totalDelta)
        }
        if model.isCurrentSnapshotSaved || !model.snapshotHistory.isEmpty {
            return "\(max(model.snapshotHistory.count, 1)) 个快照"
        }
        return nil
    }

    private var cleanupBadge: String? {
        guard model.scanResult != nil else { return nil }
        let total = model.cleanupTotalSize
        return total > 0 ? ByteFormat.string(total) : nil
    }

    private var devicesBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionTitle(title: "存储设备")
                .padding(.horizontal, 8)
            VStack(spacing: 8) {
                ForEach(model.volumes) { volume in
                    VolumeSidebarCard(volume: volume,
                                      isSelected: volume.id == model.selectedVolumeID,
                                      isScanning: model.isScanning && model.scanningRootPath == volume.id,
                                      action: { model.selectVolume(volume) })
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private var quickBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionTitle(title: "快速位置")
                .padding(.horizontal, 8)
            VStack(spacing: 2) {
                ForEach(model.sidebarLocations) { location in
                    SidebarQuickRow(location: location,
                                    isScanning: model.isScanning && model.scanningRootPath == location.path,
                                    size: model.size(for: location),
                                    action: { model.scanQuickLocation(location) })
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private var brandRow: some View {
        HStack(spacing: 10) {
            LogoMark(size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("DiskLens")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(theme.textPrimary)
                Text("磁盘透视")
                    .font(.dl(10.5, .medium))
                    .tracking(2.2)
                    .foregroundColor(theme.textSecondary)
            }
            Spacer(minLength: 0)
            Text(AppVersion.display)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(theme.textTertiary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(theme.surfaceSunken))
                .overlay(Capsule().strokeBorder(theme.border, lineWidth: 1))
                .help("DiskLens \(AppVersion.display)")
        }
    }

    private var privacyCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.accent)
                Text("完全本地分析")
                    .font(.dl(12.5, .semibold))
                    .foregroundColor(theme.textPrimary)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Circle().fill(theme.green).frame(width: 5, height: 5)
                    Text("离线")
                        .font(.dl(9.5, .semibold))
                        .foregroundColor(theme.textSecondary)
                }
            }
            Text("文件数据只留在你的 Mac 上，绝不上传。")
                .font(.dl(11, .regular))
                .foregroundColor(theme.textSecondary)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(colors: [theme.accent.opacity(0.11), theme.violet.opacity(0.07)],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }
}

// MARK: - Navigation item

struct SidebarNavItem: View {
    let title: String
    let symbol: String
    let isActive: Bool
    var isDisabled: Bool = false
    var isBusy: Bool = false
    var badge: String? = nil
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button {
            if !isDisabled { action() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(iconColor)
                    .frame(width: 18)
                Text(title)
                    .font(.dl(13.5, isActive ? .semibold : .medium))
                    .foregroundColor(textColor)
                Spacer(minLength: 4)
                if let badge {
                    Text(badge)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(isActive ? theme.accent : theme.textSecondary)
                        .lineLimit(1)
                }
                if isBusy {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .scaleEffect(0.62)
                        .frame(width: 14, height: 14)
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(rowBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isActive ? theme.accent.opacity(0.28) : Color.clear, lineWidth: 1)
            )
            .overlay(alignment: .leading) {
                if isActive {
                    Capsule()
                        .fill(theme.accent)
                        .frame(width: 3, height: 16)
                        .offset(x: -1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.42 : 1)
        .onHover { hovering = $0 }
    }

    private var rowBackground: Color {
        if isActive {
            return theme.accent.opacity(theme.isDark ? 0.13 : 0.11)
        }
        return hovering && !isDisabled ? theme.surfaceHover.opacity(theme.isDark ? 0.75 : 0.9) : .clear
    }

    private var iconColor: Color {
        if isActive { return theme.accent }
        return hovering && !isDisabled ? theme.textPrimary : theme.textSecondary
    }

    private var textColor: Color {
        if isActive { return theme.textPrimary }
        return isDisabled ? theme.textTertiary : theme.textSecondary
    }
}

// MARK: - Volume card

struct VolumeSidebarCard: View {
    let volume: VolumeInfo
    let isSelected: Bool
    let isScanning: Bool
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var hovering = false

    private var barColors: [Color] {
        if volume.usedFraction > 0.88 { return [theme.orange, theme.red] }
        if volume.usedFraction > 0.75 { return [theme.amber, theme.orange] }
        return [theme.accent, theme.blue]
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 9) {
                    IconTile(symbol: volume.symbol,
                             rgb: volume.isRoot ? RGBColor(0x60A5FA) : RGBColor(0xFBBF24),
                             size: 28, corner: 8, iconScale: 0.48)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(volume.name)
                                .font(.dl(13, .semibold))
                                .foregroundColor(theme.textPrimary)
                                .lineLimit(1)
                            if isScanning {
                                ProgressView().controlSize(.small).scaleEffect(0.55).frame(width: 11, height: 11)
                            }
                        }
                        Text("已用 \(ByteFormat.string(volume.used)) / \(ByteFormat.string(volume.total))")
                            .font(.system(size: 10.5, weight: .regular, design: .rounded))
                            .foregroundColor(theme.textTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(theme.accent)
                    }
                }
                UsageBar(fraction: volume.usedFraction, height: 5, colors: barColors, track: theme.track)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? theme.accent.opacity(0.32) : (hovering ? theme.borderStrong : theme.border), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("\(volume.name) · \(volume.fileSystem) · \(volume.kindLabel) · 可用 \(ByteFormat.string(volume.available))")
    }

    private var cardBackground: Color {
        if isSelected { return theme.surfaceRaised.opacity(theme.isDark ? 0.95 : 0.9) }
        return hovering ? theme.surfaceHover.opacity(theme.isDark ? 0.7 : 0.8) : theme.surfaceSunken.opacity(theme.isDark ? 0.45 : 0.55)
    }
}

// MARK: - Quick location row

struct SidebarQuickRow: View {
    let location: QuickLocation
    let isScanning: Bool
    let size: UInt64?
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: location.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.category(location.paletteIndex).lightened(0.1).color)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Theme.category(location.paletteIndex).color(0.13))
                    )
                Text(location.title)
                    .font(.dl(13, .medium))
                    .foregroundColor(hovering ? theme.textPrimary : theme.textSecondary)
                Spacer(minLength: 4)
                if isScanning {
                    ProgressView().controlSize(.small).scaleEffect(0.6).frame(width: 12, height: 12)
                } else if let size {
                    Text(ByteFormat.string(size))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.textTertiary)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 33)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hovering ? theme.surfaceHover.opacity(theme.isDark ? 0.7 : 0.8) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("分析「\(location.title)」的磁盘占用")
    }
}
