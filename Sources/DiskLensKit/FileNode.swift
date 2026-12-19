import Foundation

/// A node in the scanned file tree.
///
/// Instances are created on a background queue, then treated as read-mostly on
/// the main thread. Mutations (recycling an item) go through small helper
/// methods so every ancestor stays in sync.
public final class FileNode: Identifiable {
    public let id: Int
    public let name: String
    public let flags: UInt32
    public let errorCode: UInt32
    public let depth: Int
    /// Last modification time reported by the filesystem, when available.
    public let modifiedAt: Date?

    public var logicalSize: UInt64
    public var allocatedSize: UInt64
    public var fileCount: Int
    public var ownLogicalSize: UInt64
    public var ownAllocatedSize: UInt64

    public internal(set) var children: [FileNode]
    public weak var parent: FileNode?

    /// Only set on the root node. Every other node derives its URL from its
    /// parent chain, which keeps memory low even for huge trees.
    public let rootURL: URL?

    /// Hidden marker used after a node has been recycled.
    public var isRemoved: Bool = false

    public init(id: Int,
                name: String,
                flags: UInt32,
                errorCode: UInt32,
                depth: Int,
                logicalSize: UInt64,
                allocatedSize: UInt64,
                fileCount: Int,
                ownLogicalSize: UInt64,
                ownAllocatedSize: UInt64,
                parent: FileNode?,
                rootURL: URL?,
                modifiedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.flags = flags
        self.errorCode = errorCode
        self.depth = depth
        self.modifiedAt = modifiedAt
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.fileCount = fileCount
        self.ownLogicalSize = ownLogicalSize
        self.ownAllocatedSize = ownAllocatedSize
        self.parent = parent
        self.children = []
        self.rootURL = rootURL
    }

    public var isDirectory: Bool { flags & FileNodeFlags.directory != 0 }
    public var isSymlink: Bool { flags & FileNodeFlags.symlink != 0 }
    public var isHidden: Bool { flags & FileNodeFlags.hidden != 0 }
    public var isPackage: Bool { flags & FileNodeFlags.package != 0 }
    public var hasReadError: Bool { flags & FileNodeFlags.error != 0 }
    public var isMountPoint: Bool { flags & FileNodeFlags.mount != 0 }
    public var isRoot: Bool { parent == nil }

    /// Disk usage used for sorting and visualisations. Files always have a
    /// meaningful allocated size thanks to the scanner fallback.
    public var size: UInt64 { allocatedSize }
    public var logical: UInt64 { logicalSize }

    public var url: URL {
        if let rootURL { return rootURL }
        if let parent { return parent.url.appendingPathComponent(name) }
        return URL(fileURLWithPath: name)
    }

    /// Path relative to the scan root, e.g. `Library/Caches`. The root returns
    /// an empty string.
    public var relativePath: String {
        if parent == nil { return "" }
        var parts: [String] = []
        var cursor: FileNode? = self
        while let node = cursor, node.parent != nil {
            parts.append(node.name)
            cursor = node.parent
        }
        return parts.reversed().joined(separator: "/")
    }

    /// Parent path relative to the scan root, e.g. `Library` for `Library/Caches`.
    public var relativeParentPath: String {
        guard let parent, parent.parent != nil else { return "" }
        return parent.relativePath
    }

    /// Full path string from the root URL. `url.path` is usually enough; this
    /// also works for the synthetic root name.
    public var fullPath: String {
        if parent == nil, let rootURL { return rootURL.path }
        return url.path
    }

    /// Number of direct children that are directories.
    public var subdirectoryCount: Int {
        children.reduce(0) { $0 + ($1.isDirectory ? 1 : 0) }
    }

    /// The top-level child under the scan root that contains this node.
    public var topLevelAncestor: FileNode {
        var cursor = self
        while let parent = cursor.parent, parent.parent != nil {
            cursor = parent
        }
        return cursor
    }

    public func childrenSortedBySize() -> [FileNode] {
        children.sorted { lhs, rhs in
            if lhs.size != rhs.size { return lhs.size > rhs.size }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Removes `child` from this node's children.
    public func detach(_ child: FileNode) {
        if let index = children.firstIndex(where: { $0 === child }) {
            children.remove(at: index)
        }
    }

    /// Attaches `child` under this node. Used when assembling synthetic trees
    /// for rule tests; scans build their trees through the C scanner instead.
    public func attach(_ child: FileNode) {
        child.parent = self
        if !children.contains(where: { $0 === child }) {
            children.append(child)
        }
    }
}

public enum FileNodeFlags {
    public static let directory: UInt32 = 1 << 0
    public static let symlink: UInt32 = 1 << 1
    public static let hidden: UInt32 = 1 << 2
    public static let package: UInt32 = 1 << 3
    public static let error: UInt32 = 1 << 4
    public static let mount: UInt32 = 1 << 5
}
