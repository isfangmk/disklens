import SwiftUI
import DiskLensKit

struct TopBarView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    @Binding var appearance: AppearanceMode

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(pageTitle)
                    .font(.dl(17, .bold))
                    .foregroundColor(theme.textPrimary)
                Text(pageSubtitle)
                    .font(.dl(11.5, .regular))
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 12)
            appearanceMenu
            ActionButton(title: "打开文件夹", symbol: "folder", style: .secondary) {
                model.openFolderPicker()
            }
            .help("选择任意文件夹进行分析 (⌘O)")
            primaryButton
        }
        .padding(.horizontal, 26)
        .padding(.top, 32)
        .frame(height: 76, alignment: .top)
        .frame(maxWidth: .infinity)
    }

    private var pageTitle: String {
        if model.route == .cleanup && model.scanResult != nil {
            return "清理建议"
        }
        if model.route == .insights && model.scanResult != nil {
            return "文件洞察"
        }
        if model.route == .changes && model.scanResult != nil {
            return "变化对比"
        }
        if model.route == .analyze && (model.isScanning || model.scanResult != nil) {
            return "空间分析"
        }
        return "概览"
    }

    private var pageSubtitle: String {
        if model.isScanning {
            return "正在透视 \(model.scanningDisplayName) · \(model.scanningRootPath)"
        }
        if model.route == .cleanup, let result = model.scanResult {
            return "\(result.displayName) · 扫描范围 \(abbreviatedPath(result.rootURL.path)) · 预计可释放 \(ByteFormat.string(model.cleanupTotalSize))"
        }
        if model.route == .insights, let result = model.scanResult {
            let stats = model.fileTypeStatistics()
            if let top = stats.breakdowns.first {
                return "\(result.displayName) · 已归类 \(CountFormat.string(stats.totalItems)) 项 · 最大类型 \(top.title) \(PercentageFormat.string(top.share))"
            }
            return "\(result.displayName) · 没有可归类的非空文件"
        }
        if model.route == .changes, let result = model.scanResult, let current = model.currentSnapshot {
            if let comparison = model.snapshotComparison {
                return "\(result.displayName) · \(ByteFormat.string(comparison.previous.totalAllocated)) → \(ByteFormat.string(current.totalAllocated)) · 变化 \(SignedByteFormat.string(comparison.totalDelta))"
            }
            return "\(result.displayName) · 当前占用 \(ByteFormat.string(current.totalAllocated)) · 尚无历史快照可对比"
        }
        if model.route == .analyze, let result = model.scanResult {
            return "\(result.displayName) · 已分析 \(ByteFormat.string(result.totalAllocated)) · \(DateFormat.relative(result.createdAt))"
        }
        if let volume = model.selectedVolume {
            return "\(volume.name) · \(ByteFormat.string(volume.total)) · \(volume.fileSystem) · \(volume.kindLabel)"
        }
        return "本地磁盘分析"
    }

    private func abbreviatedPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    private var appearanceMenu: some View {
        AppearanceMenuButton(appearance: $appearance)
    }

    @ViewBuilder
    private var primaryButton: some View {
        if model.isScanning {
            ActionButton(title: "停止扫描", symbol: "stop.fill", style: .danger, minWidth: 122) {
                model.cancelScan()
            }
            .help("取消当前扫描")
        } else if (model.route == .analyze || model.route == .insights || model.route == .changes || model.route == .cleanup) && model.scanResult != nil {
            ActionButton(title: "重新扫描", symbol: "arrow.clockwise", style: .primary, minWidth: 122) {
                model.rescan()
            }
            .help("重新扫描当前项目 (⌘R)")
        } else {
            ActionButton(title: "扫描 \(model.selectedVolume?.name ?? "磁盘")", symbol: "magnifyingglass", style: .primary, minWidth: 122) {
                model.scanSelectedVolume()
            }
            .help("全面扫描 \(model.selectedVolume?.name ?? "磁盘")")
        }
    }
}

struct AppearanceMenuButton: View {
    @Binding var appearance: AppearanceMode
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Menu {
            ForEach(AppearanceMode.allCases) { mode in
                Button {
                    appearance = mode
                } label: {
                    HStack {
                        Label(mode.title, systemImage: mode.symbol)
                        if appearance == mode {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: appearance.symbol)
                    .font(.system(size: 12, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(0.7)
            }
            .foregroundColor(hovering ? theme.textPrimary : theme.textSecondary)
            .frame(width: 56, height: 36)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hovering ? theme.surfaceHover : theme.surfaceRaised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(hovering ? theme.borderStrong : theme.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .help("切换外观：\(appearance.title)")
    }
}
