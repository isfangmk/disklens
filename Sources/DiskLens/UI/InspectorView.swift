import SwiftUI
import DiskLensKit

struct InspectorView: View {
    let node: FileNode
    let isCurrentFolder: Bool
    let scanTotal: UInt64
    var onEnterFolder: (FileNode) -> Void
    var onReveal: (FileNode) -> Void
    var onCopyPath: (FileNode) -> Void
    var onDelete: (FileNode) -> Void
    var onSelectChild: (FileNode) -> Void

    @Environment(\.theme) private var theme

    private var visual: FileVisual { FileVisuals.visual(for: node, theme: theme) }

    private var displayPath: String {
        let path = node.fullPath
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    private var topChildren: [FileNode] {
        node.childrenSortedBySize().filter { !$0.isRemoved }.prefix(4).map { $0 }
    }

    private var deleteDisabled: Bool {
        node.isRoot || node.isMountPoint
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    inspectorHeader
                    Spacer().frame(height: 12)
                    hero
                    Spacer().frame(height: 12)
                    pathBox
                    Spacer().frame(height: 13)
                    sizeBlock
                }
                Group {
                    Spacer().frame(height: 12)
                    statsGrid
                    Spacer().frame(height: 13)
                    actions
                }
                Group {
                    if !topChildren.isEmpty {
                        Spacer().frame(height: 13)
                        childrenSection
                    }
                    notes
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
        .shadow(color: theme.shadow.opacity(0.65), radius: 16, x: 0, y: 8)
    }

    // MARK: Header

    private var inspectorHeader: some View {
        HStack {
            Text("检视器")
                .font(.dl(10.5, .bold))
                .tracking(1.6)
                .foregroundColor(theme.textTertiary)
            Spacer()
            if isCurrentFolder {
                PillLabel(text: "当前目录", symbol: "folder.fill", color: theme.textSecondary)
            } else {
                PillLabel(text: "已选中", symbol: "checkmark.circle.fill", color: theme.accent)
            }
        }
    }

    // MARK: Hero

    private var hero: some View {
        HStack(alignment: .center, spacing: 12) {
            IconTile(symbol: visual.symbol, rgb: visual.tintRGB, size: 56, corner: 16, iconScale: 0.44)
            VStack(alignment: .leading, spacing: 5) {
                Text(node.name)
                    .font(.dl(16.5, .bold))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Text(FileKinds.label(for: node))
                        .font(.dl(11.5, .medium))
                        .foregroundColor(theme.textSecondary)
                        .lineLimit(1)
                    if node.isPackage {
                        PillLabel(text: "包", color: theme.violet)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Path

    private var pathBox: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(displayPath)
                .font(.dl(11, .regular))
                .foregroundColor(theme.textSecondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                onCopyPath(node)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(theme.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.surfaceHover))
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(PressableButtonStyle(scale: 0.92))
            .help("复制完整路径")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.surfaceSunken)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    // MARK: Size

    private var sizeBlock: some View {
        let parts = ByteFormat.parts(node.size)
        let share = Double(node.size) / Double(max(scanTotal, 1))
        return VStack(alignment: .leading, spacing: 4) {
            Text("占用空间（已分配）")
                .font(.dl(10.5, .semibold))
                .foregroundColor(theme.textTertiary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(parts.number)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(parts.unit)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundColor(theme.textSecondary)
                Spacer(minLength: 4)
                Text("占扫描 \(PercentageFormat.string(share))")
                    .font(.dl(11.5, .semibold))
                    .foregroundColor(theme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(theme.accentSoft))
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                Text("逻辑大小 \(ByteFormat.string(node.logical))")
                    .font(.dl(11.5, .regular))
                    .foregroundColor(theme.textSecondary)
                if node.allocatedSize > 0 && node.logicalSize == 0 {
                    Text("· 稀疏文件")
                        .font(.dl(11.5, .regular))
                        .foregroundColor(theme.textTertiary)
                }
            }
            .lineLimit(1)
        }
    }

    // MARK: Stats grid

    private var statsGrid: some View {
        let stats: [(String, String)] = [
            ("包含文件", node.isDirectory ? CountFormat.string(node.fileCount) : "1"),
            ("直接子项", node.isDirectory ? "\(CountFormat.string(node.children.count)) 项" : "—"),
            ("子文件夹", node.isDirectory ? CountFormat.string(node.subdirectoryCount) : "—"),
            ("占扫描总量", PercentageFormat.string(Double(node.size) / Double(max(scanTotal, 1))))
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 6) {
            ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
                VStack(alignment: .leading, spacing: 3) {
                    Text(stat.0)
                        .font(.dl(10, .semibold))
                        .foregroundColor(theme.textTertiary)
                        .lineLimit(1)
                    Text(stat.1)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(theme.surfaceSunken.opacity(theme.isDark ? 0.85 : 0.7))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(theme.border.opacity(0.8), lineWidth: 1)
                )
            }
        }
    }

    // MARK: Actions

    private var actions: some View {
        VStack(spacing: 8) {
            if node.isDirectory && !isCurrentFolder {
                ActionButton(title: "进入文件夹", symbol: "folder.fill", style: .primary, compact: true, fillWidth: true) {
                    onEnterFolder(node)
                }
                .help("在分析视图中打开这个文件夹")
            }
            HStack(spacing: 8) {
                ActionButton(title: "在访达中显示", symbol: "arrow.up.forward.square", style: .secondary, compact: true, fillWidth: true) {
                    onReveal(node)
                }
                IconButton(symbol: "doc.on.doc", size: 30, iconSize: 11.5, help: "复制路径") {
                    onCopyPath(node)
                }
            }
            Button {
                onDelete(node)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("移到废纸篓…")
                        .font(.dl(12, .semibold))
                }
                .foregroundColor(theme.red.opacity(deleteDisabled ? 0.5 : 1))
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(theme.red.opacity(deleteDisabled ? 0.05 : 0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(theme.red.opacity(deleteDisabled ? 0.10 : 0.24), lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(deleteDisabled)
            .help(deleteDisabled ? (node.isRoot ? "扫描根目录无法移除" : "挂载点已跳过，无法移除") : "移到废纸篓（会先确认）")

            if deleteDisabled {
                Text(node.isRoot ? "扫描根目录无法移除" : "挂载点已跳过，无法移除")
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textTertiary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: Largest children

    private var childrenSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(theme.divider).frame(height: 1).padding(.bottom, 3)
            HStack {
                Text("占用最大的子项")
                    .font(.dl(11, .bold))
                    .tracking(0.6)
                    .foregroundColor(theme.textSecondary)
                Spacer()
                Text("共 \(CountFormat.string(node.children.count)) 项")
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textTertiary)
            }
            VStack(spacing: 2) {
                ForEach(topChildren) { child in
                    InspectorChildRow(child: child,
                                      share: Double(child.size) / Double(max(node.size, 1)),
                                      isSelected: false) {
                        onSelectChild(child)
                    }
                }
            }
        }
    }

    // MARK: Notes

    @ViewBuilder
    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            if node.hasReadError {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(theme.amber)
                    Text("部分内容因权限限制未能读取，占用可能偏小。")
                        .font(.dl(11, .regular))
                        .foregroundColor(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.amber.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.amber.opacity(0.22), lineWidth: 1))
            }
            if node.isPackage {
                Text("此项在扫描中作为单个项目处理，双击不会进入其内部。")
                    .font(.dl(11, .regular))
                    .foregroundColor(theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if node.isDirectory {
                Text(isCurrentFolder
                     ? (node.children.isEmpty ? "这个文件夹是空的。" : "悬停查看 · 单击选中 · 双击进入")
                     : "单击空白处取消选中")
                    .font(.dl(11, .regular))
                    .foregroundColor(theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 8)
    }
}

struct InspectorChildRow: View {
    let child: FileNode
    let share: Double
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var hovering = false

    private var visual: FileVisual { FileVisuals.visual(for: child, theme: theme) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: visual.symbol)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(visual.tint)
                        .frame(width: 14)
                    Text(child.name)
                        .font(.dl(12, .medium))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(ByteFormat.string(child.size))
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                    Text(PercentageFormat.string(share))
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.textTertiary)
                        .frame(width: 40, alignment: .trailing)
                        .lineLimit(1)
                }
                UsageBar(fraction: share,
                         height: 4,
                         colors: [visual.tintRGB.lightened(0.10).color, visual.tintRGB.darkened(0.08).color],
                         track: theme.track)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovering ? theme.surfaceHover : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("选中「\(child.name)」")
    }
}
