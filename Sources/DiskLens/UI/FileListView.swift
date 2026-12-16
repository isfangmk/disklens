import SwiftUI
import DiskLensKit

// MARK: - Sortable list of the current folder

enum ListSortKey {
    case name
    case size
    case items
}

struct FileListView: View {
    let folder: FileNode
    let selectedNodeID: Int?
    let dataVersion: Int
    var onSelect: (FileNode) -> Void
    var onOpen: (FileNode) -> Void
    var onReveal: (FileNode) -> Void
    var onCopyPath: (FileNode) -> Void
    var onDelete: (FileNode) -> Void

    @Environment(\.theme) private var theme
    @State private var sortKey: ListSortKey = .size
    @State private var ascending = false
    @State private var hoveredID: Int?

    private let sizeWidth: CGFloat = 86
    private let shareWidth: CGFloat = 128
    private let itemsWidth: CGFloat = 72
    private let trailingWidth: CGFloat = 14

    private var rows: [FileNode] {
        // Touch dataVersion so SwiftUI re-evaluates after a removal.
        _ = dataVersion
        let children = folder.children.filter { !$0.isRemoved }
        return children.sorted { a, b in
            switch sortKey {
            case .name:
                let cmp = a.name.localizedStandardCompare(b.name)
                if cmp == .orderedSame { return a.id < b.id }
                return ascending ? cmp == .orderedAscending : cmp == .orderedDescending
            case .size:
                if a.size != b.size { return ascending ? a.size < b.size : a.size > b.size }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .items:
                let ac = a.isDirectory ? a.fileCount : 1
                let bc = b.isDirectory ? b.fileCount : 1
                if ac != bc { return ascending ? ac < bc : ac > bc }
                return a.size > b.size
            }
        }
    }

    var body: some View {
        let list = rows
        return VStack(spacing: 0) {
            headerRow
            Rectangle().fill(theme.divider).frame(height: 1)
            if list.isEmpty {
                ChartEmptyState(symbol: "folder",
                                title: "这个文件夹是空的",
                                message: "没有可显示的项目。")
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(list) { node in
                                FileListRow(node: node,
                                            share: Double(node.size) / Double(max(folder.size, 1)),
                                            isSelected: selectedNodeID == node.id,
                                            isHovered: hoveredID == node.id,
                                            onHover: { inside in
                                                if inside { hoveredID = node.id } else if hoveredID == node.id { hoveredID = nil }
                                            },
                                            onTap: {
                                                onSelect(node)
                                            },
                                            onDoubleTap: {
                                                if node.isDirectory {
                                                    onOpen(node)
                                                } else {
                                                    onReveal(node)
                                                }
                                            })
                                    .id(node.id)
                                    .contextMenu { contextMenu(for: node) }
                                Rectangle()
                                    .fill(theme.divider.opacity(0.55))
                                    .frame(height: 1)
                                    .padding(.horizontal, 14)
                                    .padding(.leading, 0)
                            }
                        }
                        .padding(.vertical, 5)
                    }
                    .onAppear {
                        // Opened with a selection already in place (for example
                        // "locate" from the large-files view or a search hit):
                        // bring that row into view once the list is laid out.
                        guard let id = selectedNodeID, list.contains(where: { $0.id == id }) else { return }
                        DispatchQueue.main.async {
                            scrollToSelection(id, proxy: proxy, animated: false)
                        }
                    }
                    .onChange(of: selectedNodeID) { newValue in
                        guard let id = newValue else { return }
                        scrollToSelection(id, proxy: proxy, animated: true)
                    }
                }
            }
        }
    }

    private func scrollToSelection(_ id: Int, proxy: ScrollViewProxy, animated: Bool) {
        guard rows.contains(where: { $0.id == id }) else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(id, anchor: .center)
            }
        } else {
            proxy.scrollTo(id, anchor: .center)
        }
    }

    // MARK: Header

    private var headerRow: some View {
        HStack(spacing: 10) {
            Button {
                toggleSort(.name)
            } label: {
                HStack(spacing: 4) {
                    Text("名称")
                    sortIndicator(for: .name)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                toggleSort(.size)
            } label: {
                HStack(spacing: 4) {
                    Text("大小")
                    sortIndicator(for: .size)
                }
                .frame(width: sizeWidth, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Text("占比")
                .frame(width: shareWidth, alignment: .trailing)

            Button {
                toggleSort(.items)
            } label: {
                HStack(spacing: 4) {
                    Text("项目")
                    sortIndicator(for: .items)
                }
                .frame(width: itemsWidth, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Color.clear.frame(width: trailingWidth, height: 1)
        }
        .font(.dl(11, .semibold))
        .foregroundColor(theme.textTertiary)
        .padding(.horizontal, 14)
        .frame(height: 38)
    }

    @ViewBuilder
    private func sortIndicator(for key: ListSortKey) -> some View {
        if sortKey == key {
            Image(systemName: ascending ? "chevron.up" : "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(theme.accent)
        } else {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 7.5, weight: .bold))
                .foregroundColor(theme.textTertiary.opacity(0.55))
        }
    }

    private func toggleSort(_ key: ListSortKey) {
        if sortKey == key {
            ascending.toggle()
        } else {
            sortKey = key
            ascending = key == .name
        }
    }

    // MARK: Context menu

    @ViewBuilder
    private func contextMenu(for node: FileNode) -> some View {
        if node.isDirectory {
            Button {
                onOpen(node)
            } label: {
                Label("进入文件夹", systemImage: "folder")
            }
        }
        Button {
            onReveal(node)
        } label: {
            Label("在访达中显示", systemImage: "arrow.up.forward.square")
        }
        Button {
            onCopyPath(node)
        } label: {
            Label("复制路径", systemImage: "doc.on.doc")
        }
        Divider()
        Button(role: .destructive) {
            onDelete(node)
        } label: {
            Label("移到废纸篓…", systemImage: "trash")
        }
        .disabled(node.isRoot || node.isMountPoint)
    }
}

struct FileListRow: View {
    let node: FileNode
    let share: Double
    let isSelected: Bool
    let isHovered: Bool
    let onHover: (Bool) -> Void
    let onTap: () -> Void
    let onDoubleTap: () -> Void

    @Environment(\.theme) private var theme

    private var visual: FileVisual { FileVisuals.visual(for: node, theme: theme) }

    private var subtitle: String {
        let kind = FileKinds.label(for: node)
        if !node.isDirectory, node.logical != node.size, node.logical > 0 {
            return "\(kind) · 逻辑大小 \(ByteFormat.string(node.logical))"
        }
        if node.isDirectory, !node.isPackage {
            return "\(kind) · \(CountFormat.string(node.subdirectoryCount)) 个子文件夹"
        }
        return kind
    }

    var body: some View {
        HStack(spacing: 10) {
            IconTile(symbol: visual.symbol, rgb: visual.tintRGB, size: 30, corner: 8, iconScale: 0.46)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(node.name)
                        .font(.dl(13.5, .medium))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if node.isSymlink {
                        Image(systemName: "link")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(theme.textTertiary)
                    }
                }
                Text(subtitle)
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(ByteFormat.string(node.size))
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(theme.textPrimary)
                .lineLimit(1)
                .frame(width: 86, alignment: .trailing)

            HStack(spacing: 8) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.track)
                        Capsule()
                            .fill(LinearGradient(colors: [visual.tintRGB.lightened(0.10).color, visual.tintRGB.darkened(0.08).color],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(share > 0 ? 3 : 0, geo.size.width * min(1, max(0, share))))
                    }
                }
                .frame(width: 64, height: 5)
                Text(share > 0 ? PercentageFormat.string(share) : "0%")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.textSecondary)
                    .lineLimit(1)
                    .frame(width: 44, alignment: .trailing)
            }
            .frame(width: 128, alignment: .trailing)

            Text(node.isDirectory ? "\(CountFormat.string(node.fileCount)) 项" : "—")
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundColor(theme.textSecondary)
                .lineLimit(1)
                .frame(width: 72, alignment: .trailing)

            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(theme.textTertiary)
                .opacity(hoveredOpacity)
                .frame(width: 14)
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(rowBackground)
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule()
                    .fill(theme.accent)
                    .frame(width: 3, height: 22)
                    .offset(x: 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onDoubleTap() }
        .onTapGesture(count: 1) { onTap() }
        .onHover(perform: onHover)
        .help(node.isDirectory ? "单击选中 · 双击进入文件夹" : "单击选中 · 双击在访达中显示")
    }

    private var hoveredOpacity: Double {
        isSelected ? 0.9 : (isHovered ? 0.7 : 0)
    }

    private var rowBackground: some View {
        Group {
            if isSelected {
                theme.selection
            } else if isHovered {
                theme.surfaceHover.opacity(theme.isDark ? 0.75 : 0.9)
            } else {
                Color.clear
            }
        }
    }
}

// MARK: - Large files

struct LargeFilesView: View {
    let items: [FileNode]
    /// Folder the list is scoped to (the current breadcrumb location).
    let folder: FileNode
    let selectedNodeID: Int?
    let dataVersion: Int
    var onSelect: (FileNode) -> Void
    var onLocate: (FileNode) -> Void
    var onReveal: (FileNode) -> Void
    var onCopyPath: (FileNode) -> Void
    var onDelete: (FileNode) -> Void

    @Environment(\.theme) private var theme
    @State private var hoveredID: Int?

    private var totalBytes: UInt64 {
        items.reduce(UInt64(0)) { $0 + $1.size }
    }

    var body: some View {
        _ = dataVersion
        let list = items
        let largest = max(list.first?.size ?? 1, 1)
        return VStack(spacing: 0) {
            // Summary header
            HStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(theme.violet)
                Text("最大的 \(list.count) 个文件")
                    .font(.dl(12.5, .semibold))
                    .foregroundColor(theme.textPrimary)
                Spacer(minLength: 8)
                if !list.isEmpty {
                    Text("合计 \(ByteFormat.string(totalBytes)) · 占当前文件夹 \(PercentageFormat.string(Double(totalBytes) / Double(max(folder.size, 1))))")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundColor(theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            Rectangle().fill(theme.divider).frame(height: 1)

            if list.isEmpty {
                ChartEmptyState(symbol: "doc.text.magnifyingglass",
                                title: "没有发现大文件",
                                message: "当前文件夹中没有占用磁盘空间的文件。")
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, node in
                            LargeFileRow(rank: index + 1,
                                         node: node,
                                         relativeShare: Double(node.size) / Double(largest),
                                         totalShare: Double(node.size) / Double(max(folder.size, 1)),
                                         isSelected: selectedNodeID == node.id,
                                         isHovered: hoveredID == node.id,
                                         onHover: { inside in
                                             if inside { hoveredID = node.id } else if hoveredID == node.id { hoveredID = nil }
                                         },
                                         onSelect: { onSelect(node) },
                                         onLocate: { onLocate(node) },
                                         onReveal: { onReveal(node) },
                                         onDelete: { onDelete(node) })
                                .id(node.id)
                                .contextMenu {
                                    Button {
                                        onLocate(node)
                                    } label: {
                                        Label("定位到所在文件夹", systemImage: "scope")
                                    }
                                    Button {
                                        onReveal(node)
                                    } label: {
                                        Label("在访达中显示", systemImage: "arrow.up.forward.square")
                                    }
                                    Button {
                                        onCopyPath(node)
                                    } label: {
                                        Label("复制路径", systemImage: "doc.on.doc")
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        onDelete(node)
                                    } label: {
                                        Label("移到废纸篓…", systemImage: "trash")
                                    }
                                }
                            if index < list.count - 1 {
                                Rectangle().fill(theme.divider.opacity(0.55)).frame(height: 1).padding(.horizontal, 14)
                            }
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
        }
    }
}

struct LargeFileRow: View {
    let rank: Int
    let node: FileNode
    let relativeShare: Double
    let totalShare: Double
    let isSelected: Bool
    let isHovered: Bool
    let onHover: (Bool) -> Void
    let onSelect: () -> Void
    let onLocate: () -> Void
    let onReveal: () -> Void
    let onDelete: () -> Void

    @Environment(\.theme) private var theme

    private var visual: FileVisual { FileVisuals.visual(for: node, theme: theme) }

    private var rankColor: Color {
        switch rank {
        case 1: return theme.amber
        case 2: return RGBColor(0xB8C4D6).color
        case 3: return RGBColor(0xE0965A).color
        default: return theme.textTertiary
        }
    }

    private var parentDisplay: String {
        let parent = node.relativeParentPath
        return parent.isEmpty ? "扫描根目录" : parent
    }

    var body: some View {
        HStack(spacing: 10) {
            Text("\(rank)")
                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(rankColor)
                .frame(width: 24, alignment: .center)

            IconTile(symbol: visual.symbol, rgb: visual.tintRGB, size: 30, corner: 8, iconScale: 0.46)

            VStack(alignment: .leading, spacing: 2) {
                Text(node.name)
                    .font(.dl(13.5, .semibold))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundColor(theme.textTertiary)
                    Text(parentDisplay)
                        .font(.dl(10.5, .regular))
                        .foregroundColor(theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 5) {
                Text(ByteFormat.string(node.size))
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(theme.track)
                            Capsule()
                                .fill(LinearGradient(colors: [theme.violet, theme.blue], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(3, geo.size.width * min(1, max(0, relativeShare))))
                        }
                    }
                    .frame(width: 72, height: 4)
                    Text(PercentageFormat.string(totalShare))
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.textSecondary)
                        .frame(width: 46, alignment: .trailing)
                }
            }
            .frame(width: 152, alignment: .trailing)

            HStack(spacing: 4) {
                IconButton(symbol: "scope", size: 26, iconSize: 10.5, help: "定位到所在文件夹") { onLocate() }
                IconButton(symbol: "arrow.up.forward.square", size: 26, iconSize: 10.5, help: "在访达中显示") { onReveal() }
                IconButton(symbol: "trash", size: 26, iconSize: 10.5, tint: theme.red.opacity(0.85), help: "移到废纸篓") { onDelete() }
            }
            .opacity(isHovered || isSelected ? 1.0 : 0.55)
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
        .background(
            Group {
                if isSelected {
                    theme.selection
                } else if isHovered {
                    theme.surfaceHover.opacity(theme.isDark ? 0.75 : 0.9)
                } else {
                    Color.clear
                }
            }
        )
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule().fill(theme.accent).frame(width: 3, height: 24).offset(x: 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onLocate() }
        .onTapGesture(count: 1) { onSelect() }
        .onHover(perform: onHover)
        .help("单击选中 · 双击定位到所在文件夹")
    }
}
