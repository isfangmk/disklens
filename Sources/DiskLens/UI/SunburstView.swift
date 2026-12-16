import SwiftUI
import DiskLensKit

struct RingLayout {
    let center: CGPoint
    let inner: CGFloat
    let outer: CGFloat
    let ring: CGFloat
    let depthCount: Int
}

struct SunburstView: View {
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

    private let maxDepth = 4

    var body: some View {
        GeometryReader { geo in
            let arcs = SunburstCache.shared.arcs(for: node, version: dataVersion)
            let layoutInfo = layout(in: geo.size)
            ZStack {
                if arcs.isEmpty || layoutInfo == nil {
                    ChartEmptyState(symbol: "chart.pie",
                                    title: "这里没有可显示的占用空间",
                                    message: "这个文件夹是空的，或者其中的项目都没有占用磁盘空间。")
                } else if let lay = layoutInfo {
                    canvas(arcs: arcs, layout: lay)
                    MouseArea(pointingHand: true,
                              onClick: { point, count in
                                  handleClick(point, count: count, arcs: arcs, layout: lay)
                              },
                              onMove: { point in
                                  handleMove(point, arcs: arcs, layout: lay)
                              },
                              onExit: { clearHover() })
                }
            }
            .onChange(of: node.id) { _ in clearHover() }
        }
    }

    // MARK: Layout

    private func layout(in size: CGSize) -> RingLayout? {
        let minSide = min(size.width, size.height)
        guard minSide > 140 else { return nil }
        let labelPad: CGFloat = min(66, max(34, minSide * 0.085))
        let outer = minSide / 2 - labelPad
        guard outer > 60 else { return nil }
        let inner = outer * 0.32
        let ring = (outer - inner) / CGFloat(maxDepth)
        return RingLayout(center: CGPoint(x: size.width / 2, y: size.height / 2),
                          inner: inner, outer: outer, ring: ring, depthCount: maxDepth)
    }

    // MARK: Canvas + center disc

    private func canvas(arcs: [SunburstArc], layout lay: RingLayout) -> some View {
        let hoveredArc = hoveredID.flatMap { id in arcs.first(where: { $0.id == id }) }
        let discDiameter = max(40, (lay.inner - 8) * 2)
        return ZStack {
            Canvas { context, size in
                draw(arcs: arcs, layout: lay, context: &context)
            }
            .allowsHitTesting(false)

            Circle()
                .fill(theme.surface)
                .frame(width: discDiameter, height: discDiameter)
                .overlay(Circle().strokeBorder(theme.border, lineWidth: 1))
                .shadow(color: theme.shadow, radius: 18, x: 0, y: 8)
                .allowsHitTesting(false)

            centerContent(hovered: hoveredArc, discDiameter: discDiameter)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func centerContent(hovered: SunburstArc?, discDiameter: CGFloat) -> some View {
        let width = discDiameter * 0.84
        VStack(spacing: 2) {
            if let arc = hovered {
                Text(arc.name)
                    .font(.dl(min(13, discDiameter * 0.095), .semibold))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(ByteFormat.string(arc.size))
                    .font(.system(size: min(21, discDiameter * 0.17), weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                Text("占当前 \(PercentageFormat.string(Double(arc.size) / Double(max(node.size, 1))))")
                    .font(.dl(min(11, discDiameter * 0.085), .medium))
                    .foregroundColor(theme.accent)
                    .lineLimit(1)
            } else {
                Text("当前目录")
                    .font(.dl(min(10.5, discDiameter * 0.08), .semibold))
                    .foregroundColor(theme.textTertiary)
                    .tracking(0.6)
                Text(node.name)
                    .font(.dl(min(16, max(10, discDiameter * 0.125)), .bold))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(ByteFormat.string(node.size))
                    .font(.system(size: min(14, max(9, discDiameter * 0.115)), weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("\(CountFormat.string(positiveChildCount)) 个项目")
                    .font(.dl(min(10.5, discDiameter * 0.08), .regular))
                    .foregroundColor(theme.textTertiary)
                    .lineLimit(1)
            }
        }
        .frame(width: width)
    }

    private var positiveChildCount: Int {
        node.children.reduce(0) { $0 + (($1.size > 0 && !$1.isRemoved) ? 1 : 0) }
    }

    // MARK: Interaction

    private func arc(at point: CGPoint, arcs: [SunburstArc], layout lay: RingLayout) -> SunburstArc? {
        let dx = Double(point.x - lay.center.x)
        let dy = Double(point.y - lay.center.y)
        let distance = (dx * dx + dy * dy).squareRoot()
        let innerLimit = Double(lay.inner)
        let outerLimit = Double(lay.outer) + 8
        guard distance >= innerLimit, distance <= outerLimit else { return nil }
        let depth = min(maxDepth - 1, max(0, Int((distance - innerLimit) / Double(lay.ring))))
        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * Double.pi }
        let tolerance = 0.009
        return arcs.first { arc in
            arc.depth == depth && angle >= arc.startAngle - tolerance && angle <= arc.endAngle + tolerance
        }
    }

    private func handleMove(_ point: CGPoint, arcs: [SunburstArc], layout lay: RingLayout) {
        guard let hit = arc(at: point, arcs: arcs, layout: lay) else {
            clearHover()
            return
        }
        let moved = hypot(point.x - lastAnchor.x, point.y - lastAnchor.y)
        if hoveredID == hit.id && moved < 5 { return }
        hoveredID = hit.id
        lastAnchor = point
        onHover(makeInfo(for: hit, anchor: point))
    }

    private func handleClick(_ point: CGPoint, count: Int, arcs: [SunburstArc], layout lay: RingLayout) {
        guard let hit = arc(at: point, arcs: arcs, layout: lay) else {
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

    private func makeInfo(for arc: SunburstArc, anchor: CGPoint) -> HoverInfo {
        let color: RGBColor
        if arc.isAggregate {
            color = RGBColor(0x7C8BA1)
        } else {
            color = Theme.shade(forTopIndex: arc.topIndex, nodeID: arc.nodeID, depth: 0, aggregate: false)
        }
        let percent = PercentageFormat.string(Double(arc.size) / Double(max(node.size, 1)))
        let hint: String
        if arc.isAggregate {
            hint = "合并显示的其余项目"
        } else if arc.isDirectory {
            hint = "文件夹 · 单击选中 · 双击进入"
        } else {
            hint = "文件 · 单击选中查看详情"
        }
        return HoverInfo(id: arc.id,
                         title: arc.name,
                         sizeText: ByteFormat.string(arc.size),
                         percentText: "占当前 \(percent)",
                         hint: hint,
                         rgb: color,
                         anchor: anchor,
                         isAggregate: arc.isAggregate)
    }

    // MARK: Drawing

    private func draw(arcs: [SunburstArc], layout lay: RingLayout, context: inout GraphicsContext) {
        // Subtle guide rings behind the arcs.
        let guideRect = CGRect(x: lay.center.x - lay.outer - 7, y: lay.center.y - lay.outer - 7,
                               width: (lay.outer + 7) * 2, height: (lay.outer + 7) * 2)
        context.stroke(Path(ellipseIn: guideRect), with: .color(theme.textTertiary.opacity(0.16)),
                       style: StrokeStyle(lineWidth: 1, dash: [2, 5]))

        let hovered = hoveredID
        for arc in arcs where arc.id != hovered {
            let selected = selectedNodeID == arc.nodeID && !arc.isAggregate
            drawArc(arc, hovered: false, selected: selected, layout: lay, context: &context)
        }
        if let hovered, let arc = arcs.first(where: { $0.id == hovered }) {
            let selected = selectedNodeID == arc.nodeID && !arc.isAggregate
            drawArc(arc, hovered: true, selected: selected, layout: lay, context: &context)
        }

        // Callouts for wide top-level arcs.
        for arc in arcs where arc.depth == 0 && arc.span > 0.25 {
            drawCallout(arc, layout: lay, isHovered: arc.id == hovered, context: &context)
        }
    }

    private func drawArc(_ arc: SunburstArc, hovered: Bool, selected: Bool, layout lay: RingLayout, context: inout GraphicsContext) {
        let baseInner = lay.inner + CGFloat(arc.depth) * lay.ring
        let r0 = baseInner + 2.2 - (hovered ? 2.0 : 0)
        let r1 = baseInner + lay.ring - 2.2 + (hovered ? 4.5 : 0)
        let path = annularSector(center: lay.center, inner: r0, outer: r1, start: arc.startAngle, end: arc.endAngle)

        let base: RGBColor
        if arc.isAggregate {
            base = theme.isDark ? RGBColor(0x6B7A90) : RGBColor(0x9EACBF)
        } else {
            base = Theme.shade(forTopIndex: arc.topIndex, nodeID: arc.nodeID, depth: arc.depth, aggregate: false)
        }
        let top = base.lightened(hovered ? 0.18 : 0.09)
        let bottom = base.darkened(0.10)
        context.fill(path, with: .linearGradient(
            Gradient(colors: [top.color, bottom.color]),
            startPoint: CGPoint(x: lay.center.x - lay.outer, y: lay.center.y - lay.outer),
            endPoint: CGPoint(x: lay.center.x + lay.outer, y: lay.center.y + lay.outer)
        ))
        context.stroke(path, with: .color(Color.white.opacity(0.07)), lineWidth: 1)
        if selected {
            context.stroke(path, with: .color(theme.accent), lineWidth: 2.4)
        }
        if hovered {
            context.stroke(path, with: .color(Color.white.opacity(0.65)), lineWidth: 1.3)
        }
    }

    private func annularSector(center: CGPoint, inner: CGFloat, outer: CGFloat, start: Double, end: Double) -> Path {
        // Angles in SunburstArc are measured clockwise from 12 o'clock; SwiftUI's
        // Path.addArc measures from 3 o'clock, so rotate by -90°.
        let offset: Double = -Double.pi / 2
        var path = Path()
        path.addArc(center: center, radius: outer, startAngle: .radians(start + offset), endAngle: .radians(end + offset), clockwise: false)
        path.addArc(center: center, radius: inner, startAngle: .radians(end + offset), endAngle: .radians(start + offset), clockwise: true)
        path.closeSubpath()
        return path
    }

    private func drawCallout(_ arc: SunburstArc, layout lay: RingLayout, isHovered: Bool, context: inout GraphicsContext) {
        let mid = arc.midAngle
        let labelRadius = Double(lay.outer) + 18
        let x = Double(lay.center.x) + labelRadius * sin(mid)
        let y = Double(lay.center.y) - labelRadius * cos(mid)
        let offset = x - Double(lay.center.x)
        let anchor: UnitPoint
        if abs(offset) < 12 {
            anchor = .center
        } else {
            anchor = offset > 0 ? .leading : .trailing
        }
        let name = fitText(arc.name, maxWidth: 86, fontSize: 11.5)
        guard !name.isEmpty else { return }
        let text = Text(name)
            .font(.system(size: 11.5, weight: isHovered ? .bold : .medium))
            .foregroundColor(isHovered ? theme.textPrimary : theme.textSecondary)
        context.draw(text, at: CGPoint(x: x, y: y), anchor: anchor)
    }
}
