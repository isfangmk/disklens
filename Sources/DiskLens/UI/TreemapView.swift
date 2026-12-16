import SwiftUI
import DiskLensKit

struct TreemapView: View {
    let node: FileNode
    let selectedNodeID: Int?
    let dataVersion: Int
    let lookup: (Int) -> FileNode?
    var onSelect: (FileNode) -> Void
    var onOpen: (FileNode) -> Void
    var onClear: () -> Void
    var onHover: (HoverInfo?) -> Void

    @Environment(\.theme) private var theme
    @State private var hoveredID: Int?
    @State private var lastAnchor: CGPoint = .zero

    var body: some View {
        GeometryReader { geo in
            let bounds = CGRect(origin: .zero, size: geo.size)
            let items = TreemapCache.shared.items(for: node, bounds: bounds, version: dataVersion)
            let rootSize = max(node.size, 1)
            ZStack {
                if items.isEmpty {
                    ChartEmptyState(symbol: "square.grid.2x2",
                                    title: "这里没有可显示的占用空间",
                                    message: "这个文件夹是空的，或者其中的项目都没有占用磁盘空间。")
                } else {
                    Canvas { context, size in
                        draw(items: items, context: &context, size: size)
                    }
                    MouseArea(pointingHand: true,
                              onClick: { point, count in
                                  handleClick(point, count: count, items: items)
                              },
                              onMove: { point in
                                  handleMove(point, items: items, rootSize: rootSize)
                              },
                              onExit: { clearHover() })
                }
            }
            .onChange(of: node.id) { _ in clearHover() }
        }
    }

    // MARK: Interaction

    private func hitTest(_ point: CGPoint, items: [TreemapItem]) -> TreemapItem? {
        for item in items.reversed() where item.rect.contains(point) {
            return item
        }
        return nil
    }

    private func handleMove(_ point: CGPoint, items: [TreemapItem], rootSize: UInt64) {
        guard let hit = hitTest(point, items: items) else {
            clearHover()
            return
        }
        let moved = hypot(point.x - lastAnchor.x, point.y - lastAnchor.y)
        if hoveredID == hit.id && moved < 5 { return }
        hoveredID = hit.id
        lastAnchor = point
        onHover(makeInfo(for: hit, anchor: point, rootSize: rootSize))
    }

    private func handleClick(_ point: CGPoint, count: Int, items: [TreemapItem]) {
        guard let hit = hitTest(point, items: items) else {
            onClear()
            return
        }
        guard !hit.isAggregate, let target = lookup(hit.nodeID), !target.isRemoved else { return }
        onSelect(target)
        if count >= 2, target.isDirectory {
            clearHover()
            onOpen(target)
        }
    }

    private func clearHover() {
        if hoveredID != nil { hoveredID = nil }
        lastAnchor = .zero
        onHover(nil)
    }

    private func makeInfo(for item: TreemapItem, anchor: CGPoint, rootSize: UInt64) -> HoverInfo {
        let color: RGBColor
        if item.isAggregate {
            color = RGBColor(0x94A3B8)
        } else {
            color = Theme.shade(forTopIndex: item.topIndex, nodeID: item.nodeID, depth: 0, aggregate: false)
        }
        let percent = PercentageFormat.string(Double(item.size) / Double(rootSize))
        let hint: String
        if item.isAggregate {
            hint = "合并显示的其余项目"
        } else if item.isDirectory {
            hint = "文件夹 · 单击选中 · 双击进入"
        } else {
            hint = "文件 · 单击选中查看详情"
        }
        return HoverInfo(id: item.id,
                         title: item.name,
                         sizeText: ByteFormat.string(item.size),
                         percentText: "占当前 \(percent)",
                         hint: hint,
                         rgb: color,
                         anchor: anchor,
                         isAggregate: item.isAggregate)
    }

    // MARK: Drawing

    private func draw(items: [TreemapItem], context: inout GraphicsContext, size: CGSize) {
        for item in items {
            let selected = selectedNodeID == item.nodeID && !item.isAggregate
            let hovered = hoveredID == item.id && !selected
            drawCell(item, selected: selected, hovered: hovered, context: &context)
        }
    }

    private func drawCell(_ item: TreemapItem, selected: Bool, hovered: Bool, context: inout GraphicsContext) {
        let rect = item.rect
        guard rect.width > 1.2, rect.height > 1.2 else { return }

        let baseRadius: CGFloat = item.depth == 0 ? 8 : 5
        let radius = min(baseRadius, min(rect.width, rect.height) * 0.26)
        let shape = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)

        let base: RGBColor
        if item.isAggregate {
            base = theme.isDark ? RGBColor(0x5E6E86) : RGBColor(0x9AA8BC)
        } else {
            base = Theme.shade(forTopIndex: item.topIndex, nodeID: item.nodeID, depth: item.depth, aggregate: false)
        }
        let top = item.isAggregate ? base.lightened(0.06) : base.lightened(0.12)
        let bottom = base.darkened(item.isAggregate ? 0.06 : 0.10)

        context.fill(shape, with: .linearGradient(
            Gradient(colors: [top.color, bottom.color]),
            startPoint: CGPoint(x: rect.minX, y: rect.minY),
            endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
        ))

        // Soft top sheen for a glassy finish.
        if rect.width > 30, rect.height > 24, !item.isAggregate {
            let sheenRect = CGRect(x: rect.minX + 1, y: rect.minY + 1, width: rect.width - 2, height: min(rect.height * 0.36, 26))
            let sheenPath = Path(roundedRect: sheenRect, cornerRadius: max(1, radius - 1), style: .continuous)
            context.fill(sheenPath, with: .linearGradient(
                Gradient(colors: [Color.white.opacity(item.depth == 0 ? 0.15 : 0.10), Color.white.opacity(0.0)]),
                startPoint: CGPoint(x: sheenRect.midX, y: sheenRect.minY),
                endPoint: CGPoint(x: sheenRect.midX, y: sheenRect.maxY)
            ))
        }

        if hovered {
            context.fill(shape, with: .color(Color.white.opacity(0.13)))
            context.stroke(shape, with: .color(Color.white.opacity(0.62)), lineWidth: 1.4)
        }
        if selected {
            let border = shape.strokedPath(StrokeStyle(lineWidth: 2.6, lineJoin: .round))
            context.stroke(border, with: .color(Color.black.opacity(0.28)), lineWidth: 2.6 + 2.5)
            context.stroke(shape, with: .color(theme.accent), lineWidth: 2.6)
        }

        let labelColor: Color = base.isLight ? Color(hex: 0x0B1420) : Color.white
        drawLabels(item: item, labelColor: labelColor, context: &context)
    }

    /// Labels that only manage to show a single character plus an ellipsis add
    /// noise on tiny cells, so they are skipped.
    private func usefulLabel(_ text: String) -> Bool {
        if text.isEmpty { return false }
        if text.hasSuffix("…") {
            return text.dropLast().trimmingCharacters(in: .whitespaces).count >= 2
        }
        return true
    }

    private func drawLabels(item: TreemapItem, labelColor: Color, context: inout GraphicsContext) {
        let rect = item.rect
        let nameFontSize: CGFloat = item.depth == 0 ? 12 : 10.5
        let sizeFontSize: CGFloat = item.depth == 0 ? 11 : 9.5

        if item.headerHeight > 0 {
            let midY = rect.minY + item.headerHeight / 2
            let available = rect.width - 18
            guard available > 34 else { return }
            let sizeText = ByteFormat.string(item.size)
            let sizeWidth = TextMetrics.estimate(sizeText, fontSize: sizeFontSize) + 2
            let showSize = available > sizeWidth + 64
            let nameBudget = showSize ? available - sizeWidth - 10 : available
            let candidate = fitText(item.name, maxWidth: nameBudget, fontSize: nameFontSize)
            let name = usefulLabel(candidate) ? candidate : ""
            if !name.isEmpty {
                let text = Text(name)
                    .font(.system(size: nameFontSize, weight: .semibold))
                    .foregroundColor(labelColor.opacity(0.96))
                context.draw(text, at: CGPoint(x: rect.minX + 9, y: midY), anchor: .leading)
            }
            if showSize {
                let text = Text(sizeText)
                    .font(.system(size: sizeFontSize, weight: .semibold, design: .rounded))
                    .foregroundColor(labelColor.opacity(0.70))
                context.draw(text, at: CGPoint(x: rect.maxX - 9, y: midY), anchor: .trailing)
            }
            return
        }

        // Cells that contain nested tiles but no header would have their inline
        // labels painted over by children, so only true leaves get them.
        guard !item.hasChildren else { return }

        // Leaf cell: inline labels when there is enough room.
        let inset: CGFloat = 8
        let innerWidth = rect.width - inset * 2
        guard innerWidth > 36 else { return }

        if rect.height >= 42, rect.width >= 78 {
            let candidate = fitText(item.name, maxWidth: innerWidth, fontSize: 11.5)
            let name = usefulLabel(candidate) ? candidate : ""
            if !name.isEmpty {
                let nameText = Text(name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(labelColor.opacity(0.96))
                context.draw(nameText, at: CGPoint(x: rect.minX + inset, y: rect.midY - 8), anchor: .leading)
            }
            let sizeLabel = fitText(ByteFormat.string(item.size), maxWidth: innerWidth, fontSize: 10)
            if usefulLabel(sizeLabel) {
                let sizeText = Text(sizeLabel)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(labelColor.opacity(0.72))
                context.draw(sizeText, at: CGPoint(x: rect.minX + inset, y: rect.midY + 7), anchor: .leading)
            }
        } else if rect.height >= 20, rect.width >= 64 {
            let candidate = fitText(item.name, maxWidth: innerWidth, fontSize: 10.5)
            let name = usefulLabel(candidate) ? candidate : ""
            if !name.isEmpty {
                let text = Text(name)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(labelColor.opacity(0.95))
                context.draw(text, at: CGPoint(x: rect.minX + inset, y: rect.midY), anchor: .leading)
            }
        }
    }
}
