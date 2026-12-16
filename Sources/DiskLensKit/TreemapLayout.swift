import Foundation
import CoreGraphics

/// A positioned cell of the nested treemap. Real cells reference a `FileNode`
/// by `nodeID`; synthetic aggregation cells use a negative id.
public struct TreemapItem: Identifiable, Equatable {
    /// Unique identifier (equals `nodeID`, negative for aggregated cells).
    public let id: Int
    public let nodeID: Int
    /// Final visual rectangle, already inset to create gaps between cells.
    public let rect: CGRect
    /// 0 = direct child of the displayed folder.
    public let depth: Int
    /// Index of the top-level ancestor, used to pick a colour.
    public let topIndex: Int
    public let name: String
    public let size: UInt64
    public let isDirectory: Bool
    /// Height of the title strip reserved at the top of this cell (0 if none).
    public let headerHeight: CGFloat
    /// True when nested children are drawn inside `rect`.
    public let hasChildren: Bool

    public var isAggregate: Bool { nodeID < 0 }
}

public enum TreemapLayoutEngine {
    /// Squarified treemap layout (Bruls, Huizing, van Wijk).
    /// Returns one rectangle per input value, in the same order.
    public static func squarify(values: [Double], in rect: CGRect) -> [CGRect] {
        let count = values.count
        guard count > 0 else { return [] }
        var result = [CGRect](repeating: .zero, count: count)
        guard rect.width > 0, rect.height > 0, rect.width.isFinite, rect.height.isFinite else { return result }

        let cleaned = values.map { ($0.isFinite && $0 > 0) ? $0 : 0 }
        let total = cleaned.reduce(0, +)
        guard total > 0, total.isFinite else { return result }

        let area = Double(rect.width) * Double(rect.height)
        let scale = area / total
        let areas = cleaned.map { $0 * scale }
        let order = areas.indices.filter { areas[$0] > 0 }
        guard !order.isEmpty else { return result }

        var remaining = rect

        func worstRatio(_ row: [Int], side: Double) -> Double {
            var sum = 0.0
            var maxArea = 0.0
            var minArea = Double.greatestFiniteMagnitude
            for index in row {
                let value = areas[index]
                sum += value
                if value > maxArea { maxArea = value }
                if value < minArea { minArea = value }
            }
            guard sum > 0, side > 0, minArea > 0 else { return .greatestFiniteMagnitude }
            let sideSquared = side * side
            let sumSquared = sum * sum
            return max(sideSquared * maxArea / sumSquared, sumSquared / (sideSquared * minArea))
        }

        func layoutRow(_ row: [Int]) {
            guard !row.isEmpty, remaining.width > 0, remaining.height > 0 else { return }
            let sum = row.reduce(0.0) { $0 + areas[$1] }
            let width = Double(remaining.width)
            let height = Double(remaining.height)
            let left = Double(remaining.minX)
            let top = Double(remaining.minY)

            if width >= height {
                // Vertical column along the left edge.
                let columnWidth = min(width, sum / height)
                guard columnWidth > 0 else { return }
                var y = top
                for (position, index) in row.enumerated() {
                    let itemHeight: Double
                    if position == row.count - 1 {
                        itemHeight = max(0, top + height - y)
                    } else {
                        itemHeight = areas[index] / columnWidth
                    }
                    result[index] = CGRect(x: left, y: y, width: columnWidth, height: itemHeight)
                    y += itemHeight
                }
                remaining = CGRect(x: remaining.minX + CGFloat(columnWidth),
                                   y: remaining.minY,
                                   width: max(0, remaining.width - CGFloat(columnWidth)),
                                   height: remaining.height)
            } else {
                // Horizontal row along the top edge.
                let rowHeight = min(height, sum / width)
                guard rowHeight > 0 else { return }
                var x = left
                for (position, index) in row.enumerated() {
                    let itemWidth: Double
                    if position == row.count - 1 {
                        itemWidth = max(0, left + width - x)
                    } else {
                        itemWidth = areas[index] / rowHeight
                    }
                    result[index] = CGRect(x: x, y: top, width: itemWidth, height: rowHeight)
                    x += itemWidth
                }
                remaining = CGRect(x: remaining.minX,
                                   y: remaining.minY + CGFloat(rowHeight),
                                   width: remaining.width,
                                   height: max(0, remaining.height - CGFloat(rowHeight)))
            }
        }

        var cursor = 0
        var row: [Int] = []
        while cursor < order.count {
            let side = Double(min(remaining.width, remaining.height))
            if side <= 0 { break }
            if row.isEmpty {
                row.append(order[cursor])
                cursor += 1
                continue
            }
            let candidate = order[cursor]
            var extended = row
            extended.append(candidate)
            if worstRatio(extended, side: side) <= worstRatio(row, side: side) {
                row = extended
                cursor += 1
            } else {
                layoutRow(row)
                row.removeAll(keepingCapacity: true)
            }
        }
        if !row.isEmpty {
            layoutRow(row)
        }
        return result
    }

    private struct Unit {
        let node: FileNode?
        let name: String
        let size: UInt64
        let isDirectory: Bool
    }

    /// Builds the nested layout for the direct children of `node`.
    public static func layout(node: FileNode,
                              in bounds: CGRect,
                              maxDepth: Int = 3,
                              maxItems: Int = 900) -> [TreemapItem] {
        guard bounds.width > 24, bounds.height > 24, maxItems > 1, maxDepth >= 1 else { return [] }

        var items: [TreemapItem] = []
        items.reserveCapacity(min(maxItems, 512))
        var syntheticID = -1

        func makeUnits(_ children: [FileNode], limit: Int) -> [Unit] {
            let positive = children
                .filter { $0.size > 0 && !$0.isRemoved }
                .sorted { lhs, rhs in
                    if lhs.size != rhs.size { return lhs.size > rhs.size }
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            guard !positive.isEmpty else { return [] }
            if positive.count > limit, limit >= 2 {
                let head = positive.prefix(limit - 1)
                let tail = positive.dropFirst(limit - 1)
                let tailSize = tail.reduce(UInt64(0)) { $0 + $1.size }
                var units = head.map { Unit(node: $0, name: $0.name, size: $0.size, isDirectory: $0.isDirectory) }
                units.append(Unit(node: nil,
                                  name: "其他 \(tail.count) 项",
                                  size: tailSize,
                                  isDirectory: false))
                return units
            }
            return positive.map { Unit(node: $0, name: $0.name, size: $0.size, isDirectory: $0.isDirectory) }
        }

        func emit(unit: Unit,
                  rawRect: CGRect,
                  depth: Int,
                  topIndex: Int) {
            guard items.count < maxItems else { return }
            let gap: CGFloat = depth == 0 ? 2.5 : 1.25
            let rect = rawRect.insetBy(dx: gap, dy: gap)
            guard rect.width > 1.5, rect.height > 1.5, rect.width.isFinite, rect.height.isFinite else { return }

            let nodeID: Int
            if let node = unit.node {
                nodeID = node.id
            } else {
                syntheticID -= 1
                nodeID = syntheticID
            }

            var headerHeight: CGFloat = 0
            var childUnits: [Unit] = []
            var childArea: CGRect = .zero

            if depth + 1 < maxDepth, let node = unit.node, node.isDirectory, !node.children.isEmpty {
                let proposedHeader: CGFloat
                if rect.width >= 92 && rect.height >= 60 {
                    proposedHeader = depth == 0 ? 24 : 16
                } else {
                    proposedHeader = 0
                }
                let padSide: CGFloat = depth == 0 ? 4 : 3
                let padTop = proposedHeader > 0 ? proposedHeader + 1 : (depth == 0 ? 3 : 2)
                let padBottom: CGFloat = depth == 0 ? 4 : 3
                let inner = CGRect(x: rect.minX + padSide,
                                   y: rect.minY + padTop,
                                   width: rect.width - padSide * 2,
                                   height: rect.height - padTop - padBottom)
                if inner.width >= 5, inner.height >= 5 {
                    let limit = depth == 0 ? 18 : 14
                    let units = makeUnits(node.children, limit: limit)
                    if !units.isEmpty {
                        childUnits = units
                        childArea = inner
                        headerHeight = proposedHeader
                    }
                }
            }

            items.append(TreemapItem(id: nodeID,
                                     nodeID: nodeID,
                                     rect: rect,
                                     depth: depth,
                                     topIndex: topIndex,
                                     name: unit.name,
                                     size: unit.size,
                                     isDirectory: unit.isDirectory,
                                     headerHeight: headerHeight,
                                     hasChildren: !childUnits.isEmpty))
            guard !childUnits.isEmpty else { return }

            let childRects = squarify(values: childUnits.map { Double($0.size) }, in: childArea)
            for (index, child) in childUnits.enumerated() {
                if items.count >= maxItems { return }
                let rawChild = childRects[index]
                guard rawChild.width > 2.6, rawChild.height > 2.6 else { continue }
                emit(unit: child, rawRect: rawChild, depth: depth + 1, topIndex: topIndex)
            }
        }

        let topUnits = makeUnits(node.children, limit: 28)
        guard !topUnits.isEmpty else { return [] }
        let topArea = bounds.insetBy(dx: 2, dy: 2)
        let topRects = squarify(values: topUnits.map { Double($0.size) }, in: topArea)
        for (index, unit) in topUnits.enumerated() {
            if items.count >= maxItems { break }
            emit(unit: unit, rawRect: topRects[index], depth: 0, topIndex: index)
        }
        return items
    }
}
