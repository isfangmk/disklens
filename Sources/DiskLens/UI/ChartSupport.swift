import SwiftUI
import DiskLensKit

// MARK: - Hover payload

struct HoverInfo: Equatable {
    let id: Int
    let title: String
    let sizeText: String
    let percentText: String
    let hint: String
    let rgb: RGBColor
    let anchor: CGPoint
    let isAggregate: Bool
}

// MARK: - Layout caches

final class TreemapCache {
    static let shared = TreemapCache()
    private var key = ""
    private var cached: [TreemapItem] = []

    func items(for node: FileNode, bounds: CGRect, version: Int) -> [TreemapItem] {
        let w = Int(bounds.width.rounded())
        let h = Int(bounds.height.rounded())
        let k = "\(node.id)|\(version)|\(node.children.count)|\(node.size)|\(w)x\(h)"
        if k == key { return cached }
        let result = TreemapLayoutEngine.layout(node: node, in: bounds, maxDepth: 4, maxItems: 1100)
        key = k
        cached = result
        return result
    }
}

final class SunburstCache {
    static let shared = SunburstCache()
    private var key = ""
    private var cached: [SunburstArc] = []

    func arcs(for node: FileNode, version: Int) -> [SunburstArc] {
        let k = "\(node.id)|\(version)|\(node.children.count)|\(node.size)"
        if k == key { return cached }
        let result = SunburstLayoutEngine.layout(root: node, maxDepth: 4, topLimit: 17, childLimit: 12, maxArcs: 520)
        key = k
        cached = result
        return result
    }
}

// MARK: - Tooltip

struct ChartTooltip: View {
    let info: HoverInfo
    let containerSize: CGSize
    @Environment(\.theme) private var theme

    var body: some View {
        let titleW = TextMetrics.estimate(info.title, fontSize: 12.5)
        let subW = TextMetrics.estimate(info.sizeText, fontSize: 13) + TextMetrics.estimate(info.percentText, fontSize: 11) + 22
        let hintW = TextMetrics.estimate(info.hint, fontSize: 10.5)
        let width = min(300, max(150, max(titleW, max(subW, hintW)) + 26))
        let height: CGFloat = 78
        let gap: CGFloat = 16
        var x = info.anchor.x + gap
        if x + width > containerSize.width - 8 {
            x = info.anchor.x - width - gap
        }
        x = min(max(8, x), max(8, containerSize.width - width - 8))
        var y = info.anchor.y + 18
        if y + height > containerSize.height - 8 {
            y = info.anchor.y - height - 14
        }
        y = min(max(8, y), max(8, containerSize.height - height - 8))

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(info.rgb.lightened(0.08).color)
                    .frame(width: 9, height: 9)
                Text(info.title)
                    .font(.dl(12.5, .semibold))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(info.sizeText)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.textPrimary)
                Text(info.percentText)
                    .font(.dl(11, .semibold))
                    .foregroundColor(theme.accent)
                    .lineLimit(1)
            }
            Text(info.hint)
                .font(.dl(10.5, .regular))
                .foregroundColor(theme.textTertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: width, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.isDark ? Color(hex: 0x0D1520).opacity(0.97) : Color.white.opacity(0.98))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.borderStrong, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(theme.isDark ? 0.45 : 0.16), radius: 16, x: 0, y: 8)
        .offset(x: x, y: y)
        .allowsHitTesting(false)
    }
}

// MARK: - Legend

struct ChartLegend: View {
    let node: FileNode
    var onSelect: ((FileNode) -> Void)? = nil

    @Environment(\.theme) private var theme
    @State private var hoveredIndex: Int?

    private var positiveChildren: [FileNode] {
        node.childrenSortedBySize().filter { $0.size > 0 && !$0.isRemoved }
    }

    var body: some View {
        let children = positiveChildren
        let visible = Array(children.prefix(5))
        let rest = children.dropFirst(5)
        HStack(spacing: 2) {
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, child in
                legendButton(name: child.name,
                             rgb: Theme.category(index),
                             isHovered: hoveredIndex == index,
                             action: onSelect.map { select in { select(child) } })
                    .layoutPriority(1)
                    .onHover { inside in
                        if inside { hoveredIndex = index } else if hoveredIndex == index { hoveredIndex = nil }
                    }
            }
            if !rest.isEmpty {
                let restBytes = rest.reduce(UInt64(0)) { $0 + $1.size }
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(Theme.aggregateColor.color)
                        .frame(width: 8, height: 8)
                    Text("其他 \(rest.count) 项")
                        .font(.dl(11.5, .medium))
                        .foregroundColor(theme.textSecondary)
                        .lineLimit(1)
                    Text(PercentageFormat.string(Double(restBytes) / Double(max(node.size, 1))))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.textTertiary)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .layoutPriority(2)
            }
            Spacer(minLength: 6)
            HStack(spacing: 5) {
                Image(systemName: "hand.tap")
                    .font(.system(size: 10, weight: .semibold))
                Text(hintText)
                    .font(.dl(10.5, .regular))
            }
            .foregroundColor(theme.textTertiary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(2)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private var hintText: String {
        onSelect == nil ? "悬停查看详情" : "单击选中 · 双击进入"
    }

    private func legendButton(name: String, rgb: RGBColor, isHovered: Bool, action: (() -> Void)?) -> some View {
        Button {
            action?()
        } label: {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(rgb.lightened(0.05).color)
                    .frame(width: 8, height: 8)
                Text(name)
                    .font(.dl(11.5, isHovered ? .semibold : .medium))
                    .foregroundColor(isHovered ? theme.textPrimary : theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .frame(maxWidth: 160, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? theme.surfaceHover : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
    }
}

// MARK: - Chart empty state

struct ChartEmptyState: View {
    let symbol: String
    let title: String
    let message: String
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(theme.surfaceSunken).frame(width: 56, height: 56)
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(theme.textTertiary)
            }
            Text(title)
                .font(.dl(15, .semibold))
                .foregroundColor(theme.textSecondary)
            Text(message)
                .font(.dl(12, .regular))
                .foregroundColor(theme.textTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}
