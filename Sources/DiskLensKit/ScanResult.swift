import Foundation

/// The complete result of one scan, including a flat lookup table for fast
/// selection, search and large-file queries.
public final class ScanResult {
    public let root: FileNode
    public let rootURL: URL
    public let displayName: String
    /// Index == FileNode.id. Entries become nil after an item is recycled.
    public var nodes: [FileNode?]
    public let createdAt: Date
    public let scanDuration: TimeInterval
    public let skippedCount: Int
    public let scannedEntries: Int
    public var directoryCount: Int
    public let volumePath: String?

    public init(root: FileNode,
                rootURL: URL,
                displayName: String,
                nodes: [FileNode?],
                createdAt: Date,
                scanDuration: TimeInterval,
                skippedCount: Int,
                scannedEntries: Int,
                directoryCount: Int,
                volumePath: String?) {
        self.root = root
        self.rootURL = rootURL
        self.displayName = displayName
        self.nodes = nodes
        self.createdAt = createdAt
        self.scanDuration = scanDuration
        self.skippedCount = skippedCount
        self.scannedEntries = scannedEntries
        self.directoryCount = directoryCount
        self.volumePath = volumePath
    }

    public var totalAllocated: UInt64 { root.allocatedSize }
    public var totalLogical: UInt64 { root.logicalSize }
    public var fileCount: Int { root.fileCount }

    public func node(id: Int?) -> FileNode? {
        guard let id, nodes.indices.contains(id) else { return nil }
        return nodes[id]
    }

    /// Returns the live node under `path`, or nil when the path is outside the
    /// scanned subtree.
    public func node(atPath path: String) -> FileNode? {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        let rootPath = rootURL.standardizedFileURL.path
        if standardized == rootPath { return root }
        let prefix = rootPath == "/" ? "/" : rootPath + "/"
        guard standardized.hasPrefix(prefix) else { return nil }
        let remainder = String(standardized.dropFirst(prefix.count))
        guard !remainder.isEmpty else { return root }
        var cursor = root
        for component in remainder.split(separator: "/") {
            guard let next = cursor.children.first(where: { $0.name == String(component) }) else {
                return nil
            }
            cursor = next
        }
        return cursor
    }

    /// All live, non-directory nodes in the whole scan sorted by allocated
    /// size (descending).
    public func largestFiles(limit: Int = 100, includeHidden: Bool = true) -> [FileNode] {
        largestFiles(in: root, limit: limit, includeHidden: includeHidden)
    }

    /// The largest live files inside `folder` (recursively), sorted by
    /// allocated size descending. Only files in the subtree are considered, so
    /// the result follows the folder the user is currently looking at. Passing
    /// the scan root yields the global top list.
    ///
    /// Selection uses a bounded min-heap: the cost is O(n log k) time and O(k)
    /// extra memory for n files in the subtree and k = `limit`. Collecting
    /// every file and sorting it instead takes several seconds on the whole
    /// disk, because hundreds of thousands of entries tie on size and hit the
    /// localized name comparison.
    public func largestFiles(in folder: FileNode, limit: Int = 100, includeHidden: Bool = true) -> [FileNode] {
        guard limit > 0, folder.isDirectory, !folder.isRemoved else { return [] }
        var heap = LargestFilesHeap(limit: limit)

        if folder === root {
            // Flat lookup table: contiguous storage, no pointer chasing.
            for case let node? in nodes {
                if node.isRemoved || node.isDirectory || node.size == 0 { continue }
                if !includeHidden && node.isHidden { continue }
                heap.consider(node)
            }
        } else {
            var stack: [FileNode] = [folder]
            while let current = stack.popLast() {
                for child in current.children where !child.isRemoved {
                    if child.isDirectory {
                        stack.append(child)
                    } else if child.size > 0 && (includeHidden || !child.isHidden) {
                        heap.consider(child)
                    }
                }
            }
        }
        return heap.sortedItems
    }

    /// Case-insensitive search over names, ordered by size.
    public func search(_ query: String, limit: Int = 120) -> [FileNode] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var matches: [FileNode] = []
        for case let node? in nodes {
            if node.isRemoved || node === root { continue }
            if node.name.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                matches.append(node)
            }
        }
        matches.sort { lhs, rhs in
            if lhs.size != rhs.size { return lhs.size > rhs.size }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        if matches.count > limit { matches.removeLast(matches.count - limit) }
        return matches
    }

    /// Removes a node (and its whole subtree) from the live tree and adjusts
    /// every ancestor's totals. Returns true when the node was part of this
    /// result. The scan root cannot be removed.
    ///
    /// The node must belong to this result and still be live. Checking object
    /// identity matters because ids restart at zero for every scan, so a node
    /// from an older scan can collide with an unrelated live node.
    @discardableResult
    public func remove(_ node: FileNode) -> Bool {
        guard nodes.indices.contains(node.id), nodes[node.id] === node else { return false }
        guard !node.isRoot, !node.isRemoved, node.parent != nil else { return false }

        var ancestors: [FileNode] = []
        var cursor = node.parent
        while let current = cursor {
            ancestors.append(current)
            cursor = current.parent
        }

        let logical = node.logicalSize
        let allocated = node.allocatedSize
        let files = node.fileCount
        let dirs = Self.directoryCount(in: node)

        for ancestor in ancestors {
            ancestor.logicalSize = ancestor.logicalSize > logical ? ancestor.logicalSize - logical : 0
            ancestor.allocatedSize = ancestor.allocatedSize > allocated ? ancestor.allocatedSize - allocated : 0
            ancestor.fileCount = max(0, ancestor.fileCount - files)
        }
        node.parent?.detach(node)
        directoryCount = max(0, directoryCount - dirs)

        markRemoved(node)
        return true
    }

    private func markRemoved(_ node: FileNode) {
        node.isRemoved = true
        if nodes.indices.contains(node.id) {
            nodes[node.id] = nil
        }
        for child in node.children {
            markRemoved(child)
        }
    }

    public static func directoryCount(in node: FileNode) -> Int {
        var count = node.isDirectory ? 1 : 0
        for child in node.children {
            count += directoryCount(in: child)
        }
        return count
    }
}

/// Bounded min-heap that keeps the `limit` best files seen so far.
///
/// "Better" means: larger allocated size, then localized name ascending, then
/// smaller id. The root of the heap is always the worst kept file so it can be
/// replaced first. The size check rejects almost every file with a single
/// integer comparison, which is what keeps a whole-disk top-100 query fast.
private struct LargestFilesHeap {
    let limit: Int
    private(set) var items: [FileNode] = []

    init(limit: Int) {
        self.limit = limit
        items.reserveCapacity(min(limit, 256))
    }

    /// True when `lhs` ranks before `rhs` in the final list.
    static func isBetter(_ lhs: FileNode, than rhs: FileNode) -> Bool {
        if lhs.size != rhs.size { return lhs.size > rhs.size }
        let order = lhs.name.localizedStandardCompare(rhs.name)
        if order != .orderedSame { return order == .orderedAscending }
        return lhs.id < rhs.id
    }

    /// Heap order: the worst kept file sits at index 0.
    private static func isWorse(_ lhs: FileNode, than rhs: FileNode) -> Bool {
        isBetter(rhs, than: lhs)
    }

    mutating func consider(_ file: FileNode) {
        if items.count < limit {
            items.append(file)
            siftUp(items.count - 1)
            return
        }
        let worst = items[0]
        if file.size < worst.size { return }
        if file.size == worst.size && !Self.isBetter(file, than: worst) { return }
        items[0] = file
        siftDown(0)
    }

    var sortedItems: [FileNode] {
        items.sorted { Self.isBetter($0, than: $1) }
    }

    private mutating func siftUp(_ index: Int) {
        var child = index
        while child > 0 {
            let parent = (child - 1) / 2
            guard Self.isWorse(items[child], than: items[parent]) else { break }
            items.swapAt(child, parent)
            child = parent
        }
    }

    private mutating func siftDown(_ index: Int) {
        var parent = index
        let count = items.count
        while true {
            let left = parent * 2 + 1
            guard left < count else { break }
            var worst = left
            let right = left + 1
            if right < count && Self.isWorse(items[right], than: items[left]) {
                worst = right
            }
            guard Self.isWorse(items[worst], than: items[parent]) else { break }
            items.swapAt(parent, worst)
            parent = worst
        }
    }
}
