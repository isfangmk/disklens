import SwiftUI
import DiskLensKit

struct AnalyzeView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    @State private var hoverInfo: HoverInfo?
    @FocusState private var searchFocused: Bool

    var body: some View {
        if let result = model.scanResult, let folder = model.currentFolder {
            VStack(spacing: 0) {
                topRow(folder: folder, result: result)
                Spacer().frame(height: 10)
                summaryBar(result: result)
                Spacer().frame(height: 12)
                mainArea(folder: folder, result: result)
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onReceive(NotificationCenter.default.publisher(for: .dlFocusSearch)) { _ in
                withAnimation(.easeInOut(duration: 0.25)) {
                    model.route = .analyze
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    searchFocused = true
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .dlSetViewMode)) { note in
                if let raw = note.object as? String, let mode = ExplorerViewMode(rawValue: raw) {
                    hoverInfo = nil
                    model.viewMode = mode
                }
            }
            .onExitCommand {
                if !model.searchText.isEmpty {
                    model.searchText = ""
                    searchFocused = false
                } else if model.selectedNodeID != nil {
                    model.clearSelection()
                } else if let current = model.currentFolder, !current.isRoot {
                    hoverInfo = nil
                    model.goUp()
                }
            }
            .onChange(of: model.viewMode) { _ in hoverInfo = nil }
            .onChange(of: model.currentFolderID) { _ in hoverInfo = nil }
        } else {
            ChartEmptyState(symbol: "chart.pie", title: "暂无分析结果", message: "请先扫描一个位置。")
        }
    }

    // MARK: Top row (breadcrumb + view switcher + search)

    private func topRow(folder: FileNode, result: ScanResult) -> some View {
        HStack(spacing: 10) {
            IconButton(symbol: "chevron.left", size: 32, iconSize: 12.5, help: "返回上一级") {
                hoverInfo = nil
                model.goUp()
            }
            .disabled(folder.isRoot)
            .opacity(folder.isRoot ? 0.4 : 1)

            breadcrumb(folder: folder)

            Spacer(minLength: 6)

            viewSwitcher
            searchField
        }
    }

    private func breadcrumb(folder: FileNode) -> some View {
        let nodes = model.breadcrumbNodes
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
                    ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                        let isLast = index == nodes.count - 1
                        Button {
                            if !isLast {
                                hoverInfo = nil
                                model.navigateToAncestor(node)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if index == 0 {
                                    Image(systemName: node.isRoot ? "internaldrive.fill" : "folder.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(isLast ? theme.accent : theme.textTertiary)
                                }
                                Text(node.name)
                                    .font(.dl(12.5, isLast ? .semibold : .medium))
                                    .foregroundColor(isLast ? theme.textPrimary : theme.textSecondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isLast ? theme.surfaceRaised : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(isLast ? theme.border : Color.clear, lineWidth: 1)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(isLast ? node.fullPath : "前往「\(node.name)」")
                        if !isLast {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundColor(theme.textTertiary.opacity(0.7))
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .onAppear {
                proxy.scrollTo(folder.id, anchor: .trailing)
            }
            .onChange(of: folder.id) { id in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(id, anchor: .trailing)
                }
            }
        }
    }

    private var viewSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(Array(ExplorerViewMode.allCases.enumerated()), id: \.element.id) { index, mode in
                let selected = model.viewMode == mode
                Button {
                    hoverInfo = nil
                    model.viewMode = mode
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode.symbol)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(selected ? theme.accent : theme.textTertiary)
                        Text(mode.title)
                            .font(.dl(12, selected ? .semibold : .medium))
                            .foregroundColor(selected ? theme.textPrimary : theme.textSecondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selected ? theme.surfaceRaised : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(selected ? theme.border : Color.clear, lineWidth: 1)
                    )
                    .shadow(color: selected ? theme.shadow.opacity(0.45) : Color.clear, radius: 4, x: 0, y: 2)
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("\(mode.title) (⌘\(index + 1))")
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
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(searchFocused ? theme.accent : theme.textTertiary)
            TextField("搜索文件或文件夹", text: $model.searchText)
                .textFieldStyle(.plain)
                .font(.dl(12.5, .regular))
                .foregroundColor(theme.textPrimary)
                .focused($searchFocused)
            if !model.searchText.isEmpty {
                Button {
                    model.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("清除搜索 (Esc)")
            } else if !searchFocused {
                Text("⌘F")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundColor(theme.textTertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(theme.surfaceHover))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 206, height: 32)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.surfaceSunken)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(searchFocused ? theme.accent.opacity(0.6) : theme.border, lineWidth: 1)
        )
        .onTapGesture {
            searchFocused = true
        }
        .help("在当前文件夹（面包屑所在位置）中搜索 (⌘F)")
    }

    // MARK: Summary bar

    private func summaryBar(result: ScanResult) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                IconTile(symbol: result.volumePath != nil ? "internaldrive.fill" : "folder.fill",
                         rgb: RGBColor(0x60A5FA), size: 24, corner: 7, iconScale: 0.5)
                Text(result.displayName)
                    .font(.dl(12.5, .semibold))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .layoutPriority(1)
                MiddleTruncatedPath(path: abbreviated(result.rootURL.path), fontSize: 11, color: theme.textTertiary)
            }
            Spacer(minLength: 6)
            HStack(spacing: 12) {
                metric("占用", ByteFormat.string(result.totalAllocated), accent: true)
                metricSeparator
                metric("文件", CountFormat.string(result.fileCount))
                metricSeparator
                metric("文件夹", CountFormat.string(result.directoryCount))
                metricSeparator
                metric("耗时", DurationFormat.string(result.scanDuration))
                if result.skippedCount > 0 {
                    metricSeparator
                    metric("跳过", CountFormat.string(result.skippedCount))
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private func metric(_ label: String, _ value: String, accent: Bool = false) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label)
                .font(.dl(9.5, .bold))
                .tracking(0.6)
                .foregroundColor(theme.textTertiary)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(accent ? theme.accent : theme.textPrimary)
                .lineLimit(1)
        }
    }

    private var metricSeparator: some View {
        Rectangle().fill(theme.divider).frame(width: 1, height: 22)
    }

    private func abbreviated(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    // MARK: Main area

    private func mainArea(folder: FileNode, result: ScanResult) -> some View {
        HStack(alignment: .top, spacing: 14) {
            contentCard(folder: folder, result: result)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            InspectorView(node: model.inspectorNode ?? folder,
                          isCurrentFolder: model.selectedNodeID == nil,
                          scanTotal: result.totalAllocated,
                          onEnterFolder: { node in
                              hoverInfo = nil
                              model.openFolder(node)
                          },
                          onReveal: { model.revealInFinder($0) },
                          onCopyPath: { model.copyPath($0) },
                          onDelete: { model.requestDelete($0) },
                          onSelectChild: { model.select($0) })
                .frame(width: 292)
                .frame(maxHeight: .infinity)
        }
    }

    private func contentCard(folder: FileNode, result: ScanResult) -> some View {
        let searching = !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(spacing: 0) {
            chartArea(folder: folder, result: result)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(theme.divider).frame(height: 1)
            footer(folder: folder, result: result)
                .frame(height: 40)
        }
        .background(theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: theme.shadow.opacity(0.65), radius: 16, x: 0, y: 8)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
        .overlay {
            if searching {
                SearchOverlay(query: model.searchText,
                              results: model.searchResults(in: folder),
                              folder: folder,
                              onPick: { node in
                                  hoverInfo = nil
                                  model.openSearchResult(node)
                              },
                              onClear: {
                                  model.searchText = ""
                              })
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .topLeading) {
            if !searching, let info = hoverInfo, model.viewMode == .treemap || model.viewMode == .sunburst {
                GeometryReader { geo in
                    ChartTooltip(info: info, containerSize: geo.size)
                }
                .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func chartArea(folder: FileNode, result: ScanResult) -> some View {
        switch model.viewMode {
        case .treemap:
            TreemapView(node: folder,
                        selectedNodeID: model.selectedNodeID,
                        dataVersion: model.dataVersion,
                        lookup: { id in model.scanResult?.node(id: id) },
                        onSelect: { node in model.select(node) },
                        onOpen: { node in
                            hoverInfo = nil
                            model.openFolder(node)
                        },
                        onClear: { model.clearSelection() },
                        onHover: { info in hoverInfo = info })
        case .sunburst:
            SunburstView(node: folder,
                         selectedNodeID: model.selectedNodeID,
                         dataVersion: model.dataVersion,
                         lookup: { id in model.scanResult?.node(id: id) },
                         onSelect: { node in model.select(node) },
                         onOpen: { node in
                             hoverInfo = nil
                             model.openFolder(node)
                         },
                         onClear: { model.clearSelection() },
                         onHover: { info in hoverInfo = info })
        case .list:
            FileListView(folder: folder,
                         selectedNodeID: model.selectedNodeID,
                         dataVersion: model.dataVersion,
                         onSelect: { node in model.select(node) },
                         onOpen: { node in
                             hoverInfo = nil
                             model.openFolder(node)
                         },
                         onReveal: { model.revealInFinder($0) },
                         onCopyPath: { model.copyPath($0) },
                         onDelete: { model.requestDelete($0) })
                .id("list-\(folder.id)")
        case .largeFiles:
            LargeFilesView(items: model.largestFiles(in: folder),
                           folder: folder,
                           selectedNodeID: model.selectedNodeID,
                           dataVersion: model.dataVersion,
                           onSelect: { node in model.select(node) },
                           onLocate: { node in
                               hoverInfo = nil
                               model.openSearchResult(node)
                               withAnimation(.easeInOut(duration: 0.2)) {
                                   model.viewMode = .list
                               }
                           },
                           onReveal: { model.revealInFinder($0) },
                           onCopyPath: { model.copyPath($0) },
                           onDelete: { model.requestDelete($0) })
                .id("large-\(folder.id)")
        }
    }

    @ViewBuilder
    private func footer(folder: FileNode, result: ScanResult) -> some View {
        switch model.viewMode {
        case .treemap, .sunburst:
            ChartLegend(node: folder, onSelect: { node in
                hoverInfo = nil
                model.select(node)
            })
        case .list:
            HStack(spacing: 6) {
                Text("共 \(CountFormat.string(folder.children.count)) 项 · \(CountFormat.string(folder.subdirectoryCount)) 个子文件夹")
                    .font(.dl(11.5, .medium))
                    .foregroundColor(theme.textSecondary)
                Spacer(minLength: 6)
                Text("单击选中 · 双击进入 · 右键查看更多操作")
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
        case .largeFiles:
            HStack(spacing: 6) {
                Text("双击文件可定位到所在文件夹并在列表中选中")
                    .font(.dl(11.5, .medium))
                    .foregroundColor(theme.textSecondary)
                Spacer(minLength: 6)
                Text("右键查看更多操作")
                    .font(.dl(10.5, .regular))
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
        }
    }
}

// MARK: - Search overlay

struct SearchOverlay: View {
    let query: String
    let results: [FileNode]
    /// Folder the search is scoped to: the folder in the breadcrumb.
    let folder: FileNode
    let onPick: (FileNode) -> Void
    let onClear: () -> Void

    @Environment(\.theme) private var theme
    @State private var hoveredID: Int?

    private var trimmed: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(theme.accent.opacity(0.14))
                        .frame(width: 32, height: 32)
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(theme.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("搜索 “\(trimmed)”")
                        .font(.dl(13.5, .semibold))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(resultSummary)
                        .font(.dl(11, .regular))
                        .foregroundColor(theme.textTertiary)
                }
                Spacer(minLength: 8)
                ActionButton(title: "清除搜索", symbol: "xmark", style: .ghost, compact: true) {
                    onClear()
                }
                .help("清除搜索 (Esc)")
            }
            .padding(.horizontal, 16)
            .frame(height: 58)
            Rectangle().fill(theme.divider).frame(height: 1)

            if results.isEmpty {
                ChartEmptyState(symbol: "magnifyingglass",
                                title: "没有找到匹配的项目",
                                message: "在「\(folder.name)」中没有名称包含 “\(trimmed)” 的文件或文件夹。\n换个关键词，或前往上一级文件夹再搜索。")
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, node in
                            SearchResultRow(node: node,
                                            scopeFolder: folder,
                                            isHovered: hoveredID == node.id,
                                            onHover: { inside in
                                                if inside { hoveredID = node.id } else if hoveredID == node.id { hoveredID = nil }
                                            },
                                            onPick: { onPick(node) })
                            if index < results.count - 1 {
                                Rectangle()
                                    .fill(theme.divider.opacity(0.55))
                                    .frame(height: 1)
                                    .padding(.horizontal, 16)
                            }
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.surface)
    }

    private var resultSummary: String {
        let scope = folder.isRoot
            ? "在整个扫描结果中匹配名称"
            : "在当前文件夹「\(folder.name)」中匹配名称"
        if results.count >= 120 {
            return "\(scope) · 显示占用空间最大的前 120 项"
        }
        return "\(scope) · 找到 \(results.count) 项"
    }
}

struct SearchResultRow: View {
    let node: FileNode
    /// Folder the search is scoped to; paths are shown relative to it.
    let scopeFolder: FileNode
    let isHovered: Bool
    let onHover: (Bool) -> Void
    let onPick: () -> Void

    @Environment(\.theme) private var theme

    private var visual: FileVisual { FileVisuals.visual(for: node, theme: theme) }

    private var locationText: String {
        var parts: [String] = []
        var cursor = node.parent
        while let current = cursor, current !== scopeFolder, current.parent != nil {
            parts.append(current.name)
            cursor = current.parent
        }
        if cursor !== scopeFolder {
            // Defensive fallback: show the path relative to the scan root.
            let parent = node.relativeParentPath
            return parent.isEmpty ? "扫描根目录" : parent
        }
        return parts.isEmpty ? "当前文件夹" : parts.reversed().joined(separator: "/")
    }

    private var kindText: String {
        if node.isDirectory {
            if node.isPackage { return "包" }
            return "文件夹"
        }
        let ext = (node.name as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "文件" : ext
    }

    var body: some View {
        Button(action: onPick) {
            HStack(spacing: 10) {
                IconTile(symbol: visual.symbol, rgb: visual.tintRGB, size: 30, corner: 8, iconScale: 0.46)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(node.name)
                            .font(.dl(13.5, .semibold))
                            .foregroundColor(theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        PillLabel(text: kindText, color: theme.textSecondary)
                    }
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundColor(theme.textTertiary)
                        Text(locationText)
                            .font(.dl(10.5, .regular))
                            .foregroundColor(theme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(ByteFormat.string(node.size))
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                    Text("占当前文件夹 \(PercentageFormat.string(Double(node.size) / Double(max(scopeFolder.size, 1))))")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.textTertiary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(theme.textTertiary)
                    .opacity(isHovered ? 0.9 : 0.35)
                    .frame(width: 14)
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(
                RoundedRectangle(cornerRadius: 0, style: .continuous)
                    .fill(isHovered ? theme.surfaceHover.opacity(theme.isDark ? 0.8 : 0.9) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover(perform: onHover)
        .help(node.isDirectory ? "进入「\(node.name)」" : "在所在文件夹中选中「\(node.name)」")
    }
}
