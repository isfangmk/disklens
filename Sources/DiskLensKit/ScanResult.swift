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
    public func largestFiles(in folder: FileNode, limit: Int = 100, includeHidden: Bool = true) -> [FileNode] {
        guard limit > 0, folder.isDirectory, !folder.isRemoved else { return [] }
        var files: [FileNode] = []
        files.reserveCapacity(min(limit * 4, 2048))
        var stack: [FileNode] = [folder]
        while let current = stack.popLast() {
            for child in current.children where !child.isRemoved {
                if child.isDirectory {
                    stack.append(child)
                } else if child.size > 0 && (includeHidden || !child.isHidden) {
                    files.append(child)
                }
            }
        }
        files.sort { lhs, rhs in
            if lhs.size != rhs.size { return lhs.size > rhs.size }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        if files.count > limit { files.removeLast(files.count - limit) }
        return files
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
