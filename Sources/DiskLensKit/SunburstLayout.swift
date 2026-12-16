import Foundation

/// One annular segment of the sunburst chart. Angles are in radians, measured
/// clockwise from 12 o'clock (0 = top, π/2 = right, π = bottom).
public struct SunburstArc: Identifiable, Equatable {
    public let id: Int
    public let nodeID: Int
    public let depth: Int
    /// Index of the top-level ancestor (used for colour selection).
    public let topIndex: Int
    /// Visual start angle, after applying the angular gap.
    public let startAngle: Double
    /// Visual end angle, after applying the angular gap.
    public let endAngle: Double
    public let name: String
    public let size: UInt64
    public let isDirectory: Bool

    public var isAggregate: Bool { nodeID < 0 }
    public var span: Double { endAngle - startAngle }
    public var midAngle: Double { (startAngle + endAngle) * 0.5 }
}

public enum SunburstLayoutEngine {
    /// Builds up to `maxDepth` rings for the children of `root`.
    public static func layout(root: FileNode,
                              maxDepth: Int = 4,
                              topLimit: Int = 17,
                              childLimit: Int = 12,
                              maxArcs: Int = 520) -> [SunburstArc] {
        guard maxDepth >= 1, maxArcs > 0 else { return [] }
        var arcs: [SunburstArc] = []
        arcs.reserveCapacity(min(maxArcs, 256))
        let fullCircle = Double.pi * 2
        var syntheticID = -1

        struct Unit {
            let node: FileNode?
            let name: String
            let size: UInt64
            let isDirectory: Bool
        }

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
                units.append(Unit(node: nil, name: "其他 \(tail.count) 项", size: tailSize, isDirectory: false))
                return units
            }
            return positive.map { Unit(node: $0, name: $0.name, size: $0.size, isDirectory: $0.isDirectory) }
        }

        func emit(unit: Unit, depth: Int, start: Double, end: Double, topIndex: Int) {
            guard arcs.count < maxArcs else { return }
            let rawSpan = end - start
            guard rawSpan > 0.002 else { return }
            let gap = min(0.0085, rawSpan * 0.11)
            let visualStart = start + gap
            let visualEnd = end - gap
            guard visualEnd > visualStart else { return }

            let nodeID: Int
            if let node = unit.node {
                nodeID = node.id
            } else {
                syntheticID -= 1
                nodeID = syntheticID
            }

            arcs.append(SunburstArc(id: nodeID,
                                    nodeID: nodeID,
                                    depth: depth,
                                    topIndex: topIndex,
                                    startAngle: visualStart,
                                    endAngle: visualEnd,
                                    name: unit.name,
                                    size: unit.size,
                                    isDirectory: unit.isDirectory))

            guard depth + 1 < maxDepth,
                  let node = unit.node,
                  node.isDirectory,
                  !node.children.isEmpty else { return }

            let childUnits = makeUnits(node.children, limit: childLimit)
            guard !childUnits.isEmpty else { return }
            let total = childUnits.reduce(0.0) { $0 + Double($1.size) }
            guard total > 0 else { return }

            var cursor = start
            for child in childUnits {
                if arcs.count >= maxArcs { break }
                let span = rawSpan * (Double(child.size) / total)
                let childStart = cursor
                let childEnd = min(end, cursor + span)
                cursor = childEnd
                guard childEnd - childStart > 0.004 else { continue }
                emit(unit: child, depth: depth + 1, start: childStart, end: childEnd, topIndex: topIndex)
            }
        }

        let topUnits = makeUnits(root.children, limit: topLimit)
        guard !topUnits.isEmpty else { return [] }
        let total = topUnits.reduce(0.0) { $0 + Double($1.size) }
        guard total > 0 else { return [] }

        var cursor = 0.0
        for (index, unit) in topUnits.enumerated() {
            if arcs.count >= maxArcs { break }
            let span = fullCircle * (Double(unit.size) / total)
            let start = cursor
            let end = min(fullCircle, cursor + span)
            cursor = end
            emit(unit: unit, depth: 0, start: start, end: end, topIndex: index)
        }
        return arcs
    }
}
