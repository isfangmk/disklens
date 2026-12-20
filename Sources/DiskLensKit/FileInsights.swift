import Foundation

// MARK: - File categories

/// Fixed, extension-based file categories used by the insights page.
///
/// Classification is purely name-based and only looks at metadata already
/// captured by the scan: no file content is read and no filesystem calls are
/// made.
public enum FileCategory: String, CaseIterable, Equatable, Codable {
    case images
    case video
    case audio
    case documents
    case code
    case archives
    case diskImages
    case applications
    case other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .images: return "图像"
        case .video: return "视频"
        case .audio: return "音频"
        case .documents: return "文稿"
        case .code: return "代码与配置"
        case .archives: return "压缩包"
        case .diskImages: return "磁盘映像与安装包"
        case .applications: return "应用与包"
        case .other: return "其他"
        }
    }

    /// Classifies a non-directory node by its file name extension. Names
    /// without an extension (including dotfiles such as `.bashrc`) fall into
    /// `.other`. Matching is case-insensitive.
    public static func classify(fileName name: String) -> FileCategory {
        guard let ext = lowercasedExtension(of: name) else { return .other }
        return classify(extension: ext)
    }

    /// Packages (`.app`, `.framework`, `.photoslibrary`, …) are classified as
    /// `.applications`; plain directories also report `.other` because the
    /// statistics pass does not count them individually.
    public static func classify(node: FileNode) -> FileCategory {
        if node.isDirectory {
            return node.isPackage ? .applications : .other
        }
        return classify(fileName: node.name)
    }

    fileprivate static func classify(extension ext: String) -> FileCategory {
        switch ext {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "tiff", "tif",
             "bmp", "svg", "raw", "cr2", "cr3", "nef", "arw", "dng", "psd", "ai",
             "sketch", "fig", "icns", "ico", "avif":
            return .images
        case "mp4", "mov", "mkv", "avi", "webm", "m4v", "flv", "wmv", "mpg",
             "mpeg", "ts", "m2ts", "3gp":
            return .video
        case "mp3", "wav", "flac", "aac", "m4a", "ogg", "aiff", "aif", "alac",
             "opus", "mid", "midi":
            return .audio
        case "pdf", "txt", "md", "markdown", "rtf", "doc", "docx", "ppt", "pptx",
             "xls", "xlsx", "csv", "pages", "numbers", "key", "epub", "tex":
            return .documents
        case "swift", "js", "mjs", "cjs", "tsx", "jsx", "py", "rb", "go", "rs",
             "c", "cc", "cpp", "cxx", "h", "hpp", "mm", "java", "kt", "kts",
             "scala", "php", "lua", "pl", "sh", "bash", "zsh", "fish", "sql",
             "json", "jsonl", "yml", "yaml", "toml", "xml", "html", "htm", "css",
             "scss", "sass", "less", "vue", "svelte", "dart", "plist", "strings",
             "xcconfig", "pbxproj", "gradle", "ipynb":
            return .code
        case "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "zst", "tgz", "tbz",
             "txz", "lz4", "lzma", "cab":
            return .archives
        case "dmg", "iso", "img", "pkg", "mpkg", "vmdk", "vhd":
            return .diskImages
        default:
            return .other
        }
    }

    fileprivate var sortOrder: Int {
        switch self {
        case .images: return 0
        case .video: return 1
        case .audio: return 2
        case .documents: return 3
        case .code: return 4
        case .archives: return 5
        case .diskImages: return 6
        case .applications: return 7
        case .other: return 8
        }
    }

    private static func lowercasedExtension(of name: String) -> String? {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let start = name.index(after: dot)
        guard start < name.endIndex else { return nil }
        return name[start...].lowercased()
    }
}

// MARK: - Type statistics

/// One category's share of the scanned bytes, along with its largest items.
public struct FileCategoryBreakdown: Identifiable, Equatable {
    public let category: FileCategory
    public let bytes: UInt64
    public let itemCount: Int
    /// Fraction of the total bytes across all categories (0...1).
    public let share: Double
    /// Largest items in this category, ordered by allocated size descending,
    /// then smaller node id. Empty when no items of this category contribute.
    public let topItems: [FileNode]

    public var id: FileCategory { category }
    public var title: String { category.title }

    public init(category: FileCategory,
                bytes: UInt64,
                itemCount: Int,
                share: Double,
                topItems: [FileNode]) {
        self.category = category
        self.bytes = bytes
        self.itemCount = itemCount
        self.share = share
        self.topItems = topItems
    }

    public static func == (lhs: FileCategoryBreakdown, rhs: FileCategoryBreakdown) -> Bool {
        guard lhs.category == rhs.category,
              lhs.bytes == rhs.bytes,
              lhs.itemCount == rhs.itemCount,
              lhs.topItems.count == rhs.topItems.count else { return false }
        return zip(lhs.topItems, rhs.topItems).allSatisfy { $0 === $1 }
    }
}

/// Result of a type-statistics pass over a `ScanResult`.
public struct FileTypeStatistics: Equatable {
    /// Non-empty categories sorted by bytes descending, then by fixed
    /// category order.
    public let breakdowns: [FileCategoryBreakdown]
    public let totalBytes: UInt64
    public let totalItems: Int
    public let limitPerCategory: Int

    public init(breakdowns: [FileCategoryBreakdown],
                totalBytes: UInt64,
                totalItems: Int,
                limitPerCategory: Int) {
        self.breakdowns = breakdowns
        self.totalBytes = totalBytes
        self.totalItems = totalItems
        self.limitPerCategory = limitPerCategory
    }

    public static let empty = FileTypeStatistics(breakdowns: [],
                                                 totalBytes: 0,
                                                 totalItems: 0,
                                                 limitPerCategory: 0)

    public var isEmpty: Bool { breakdowns.isEmpty }

    public func breakdown(for category: FileCategory) -> FileCategoryBreakdown? {
        breakdowns.first { $0.category == category }
    }
}

/// Builds category statistics from the metadata already present in a
/// `ScanResult`.
///
/// Files are classified by extension. Known package directories (`.app`,
/// `.framework`, `.photoslibrary`, …) are counted once as an `.applications`
/// item and their contents are not counted again, so `/Applications` is not
/// reduced to a pile of loose resources. Zero-byte items are ignored because
/// they do not occupy space. Plain directories are not items.
public enum FileTypeAnalyzer {
    public static let defaultLimitPerCategory = 20

    public static func statistics(for result: ScanResult,
                                  limitPerCategory: Int = defaultLimitPerCategory) -> FileTypeStatistics {
        let limit = max(0, limitPerCategory)
        let categoryCount = FileCategory.allCases.count
        var categoryBytes = [UInt64](repeating: 0, count: categoryCount)
        var categoryCounts = [Int](repeating: 0, count: categoryCount)
        var heaps: [InsightTopHeap] = (0..<categoryCount).map { _ in InsightTopHeap(limit: max(limit, 1)) }
        var totalBytes: UInt64 = 0
        var totalItems = 0
        var extensionCache: [String: FileCategory] = [:]

        func record(_ category: FileCategory, _ node: FileNode, size: UInt64) {
            let index = category.sortOrder
            categoryBytes[index] += size
            categoryCounts[index] += 1
            totalBytes += size
            totalItems += 1
            if limit > 0 {
                heaps[index].consider(node)
            }
        }

        var stack: [FileNode] = [result.root]
        while let current = stack.popLast() {
            for child in current.children where !child.isRemoved {
                if child.isDirectory {
                    if child.isPackage {
                        let size = child.size
                        if size > 0 { record(.applications, child, size: size) }
                    } else {
                        stack.append(child)
                    }
                } else {
                    let size = child.size
                    guard size > 0 else { continue }
                    let category = categoryForFile(child.name, cache: &extensionCache)
                    record(category, child, size: size)
                }
            }
        }

        var breakdowns: [FileCategoryBreakdown] = []
        breakdowns.reserveCapacity(categoryCount)
        for category in FileCategory.allCases {
            let index = category.sortOrder
            let bytes = categoryBytes[index]
            guard bytes > 0 else { continue }
            breakdowns.append(FileCategoryBreakdown(category: category,
                                                    bytes: bytes,
                                                    itemCount: categoryCounts[index],
                                                    share: Double(bytes) / Double(max(totalBytes, 1)),
                                                    topItems: limit > 0 ? heaps[index].sortedItems : []))
        }
        breakdowns.sort { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.category.sortOrder < rhs.category.sortOrder
        }
        return FileTypeStatistics(breakdowns: breakdowns,
                                  totalBytes: totalBytes,
                                  totalItems: totalItems,
                                  limitPerCategory: limit)
    }

    private static func categoryForFile(_ name: String, cache: inout [String: FileCategory]) -> FileCategory {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return .other }
        let start = name.index(after: dot)
        guard start < name.endIndex else { return .other }
        let ext = name[start...].lowercased()
        if let cached = cache[ext] { return cached }
        let category = FileCategory.classify(extension: ext)
        cache[ext] = category
        return category
    }
}

// MARK: - Time filters

/// Preset modification-time filters over the scanned files.
public enum FileTimeFilter: String, CaseIterable, Identifiable, Equatable {
    /// Modified within the last 7 days (inclusive bound).
    case recent7Days
    /// Modified within the last 30 days (inclusive bound).
    case recent30Days
    /// Not modified for more than 180 days (strict bound).
    case olderThan180Days
    /// Not modified for more than 365 days (strict bound).
    case olderThanOneYear
    /// Larger than 100 MB (decimal, strict) and not modified for more than
    /// 365 days (strict).
    case largeAndOld

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .recent7Days: return "最近 7 天"
        case .recent30Days: return "最近 30 天"
        case .olderThan180Days: return "超过 6 个月"
        case .olderThanOneYear: return "超过 1 年"
        case .largeAndOld: return "大且旧"
        }
    }

    public var detail: String {
        switch self {
        case .recent7Days: return "最近 7 天内修改的文件"
        case .recent30Days: return "最近 30 天内修改的文件"
        case .olderThan180Days: return "超过 180 天未修改的文件"
        case .olderThanOneYear: return "超过 365 天未修改的文件"
        case .largeAndOld: return "大于 100 MB 且超过 1 年未修改的文件"
        }
    }
}

/// Summary and ranked files for one `FileTimeFilter`.
public struct FileTimeFilterResult: Equatable {
    public let filter: FileTimeFilter
    /// Largest matching files (size descending, then smaller node id), capped
    /// at the requested limit.
    public let files: [FileNode]
    /// Total bytes across every matching file, not just `files`.
    public let totalBytes: UInt64
    /// Number of matching files, not just `files.count`.
    public let totalCount: Int
    public let largeFileMinimumSize: UInt64

    public init(filter: FileTimeFilter,
                files: [FileNode],
                totalBytes: UInt64,
                totalCount: Int,
                largeFileMinimumSize: UInt64 = FileTimeQuery.defaultLargeFileMinimumSize) {
        self.filter = filter
        self.files = files
        self.totalBytes = totalBytes
        self.totalCount = totalCount
        self.largeFileMinimumSize = largeFileMinimumSize
    }

    public var isTruncated: Bool { totalCount > files.count }

    public static func == (lhs: FileTimeFilterResult, rhs: FileTimeFilterResult) -> Bool {
        guard lhs.filter == rhs.filter,
              lhs.totalBytes == rhs.totalBytes,
              lhs.totalCount == rhs.totalCount,
              lhs.largeFileMinimumSize == rhs.largeFileMinimumSize,
              lhs.files.count == rhs.files.count else { return false }
        return zip(lhs.files, rhs.files).allSatisfy { $0 === $1 }
    }
}

/// Queries live files by modification time and size, using only metadata
/// captured during the scan.
///
/// Paths inside packages are regular scanned nodes and participate like any
/// other file, matching how the large-files and search queries behave. Files
/// without a modification time, directories, removed nodes and zero-byte files
/// never match.
public enum FileTimeQuery {
    public static let defaultLimit = 100
    public static let defaultLargeFileMinimumSize: UInt64 = 100_000_000
    public static let day: TimeInterval = 86_400
    public static let recent7Window: TimeInterval = 7 * day
    public static let recent30Window: TimeInterval = 30 * day
    public static let halfYearWindow: TimeInterval = 180 * day
    public static let yearWindow: TimeInterval = 365 * day

    public static func matches(_ node: FileNode,
                               filter: FileTimeFilter,
                               now: Date = Date(),
                               largeFileMinimumSize: UInt64 = defaultLargeFileMinimumSize) -> Bool {
        guard !node.isRemoved, !node.isDirectory, node.size > 0, let modified = node.modifiedAt else {
            return false
        }
        switch filter {
        case .recent7Days:
            return modified >= now.addingTimeInterval(-recent7Window)
        case .recent30Days:
            return modified >= now.addingTimeInterval(-recent30Window)
        case .olderThan180Days:
            return modified < now.addingTimeInterval(-halfYearWindow)
        case .olderThanOneYear:
            return modified < now.addingTimeInterval(-yearWindow)
        case .largeAndOld:
            return node.size > largeFileMinimumSize && modified < now.addingTimeInterval(-yearWindow)
        }
    }

    public static func files(_ filter: FileTimeFilter,
                             in result: ScanResult,
                             now: Date = Date(),
                             limit: Int = defaultLimit,
                             largeFileMinimumSize: UInt64 = defaultLargeFileMinimumSize) -> FileTimeFilterResult {
        let recent7Cutoff = now.addingTimeInterval(-recent7Window)
        let recent30Cutoff = now.addingTimeInterval(-recent30Window)
        let halfYearCutoff = now.addingTimeInterval(-halfYearWindow)
        let yearCutoff = now.addingTimeInterval(-yearWindow)
        let cap = max(0, limit)
        var heap = InsightTopHeap(limit: max(cap, 1))
        var totalBytes: UInt64 = 0
        var totalCount = 0

        // The flat table is contiguous and holds exactly the live nodes.
        for case let node? in result.nodes {
            guard !node.isRemoved, !node.isDirectory, node.size > 0, let modified = node.modifiedAt else {
                continue
            }
            let matched: Bool
            switch filter {
            case .recent7Days:
                matched = modified >= recent7Cutoff
            case .recent30Days:
                matched = modified >= recent30Cutoff
            case .olderThan180Days:
                matched = modified < halfYearCutoff
            case .olderThanOneYear:
                matched = modified < yearCutoff
            case .largeAndOld:
                matched = node.size > largeFileMinimumSize && modified < yearCutoff
            }
            guard matched else { continue }
            totalCount += 1
            totalBytes += node.size
            if cap > 0 { heap.consider(node) }
        }

        return FileTimeFilterResult(filter: filter,
                                    files: cap > 0 ? heap.sortedItems : [],
                                    totalBytes: totalBytes,
                                    totalCount: totalCount,
                                    largeFileMinimumSize: largeFileMinimumSize)
    }
}

// MARK: - Bounded selection heap

/// Bounded min-heap for insight top lists. Ranking is larger allocated size
/// first, then smaller node id. Using the id instead of a localized name for
/// ties keeps every candidate at a couple of integer comparisons, which
/// matters for categories dominated by equal-sized small files. The heap root
/// is always the worst kept item so replacements are O(log k).
private struct InsightTopHeap {
    let limit: Int
    private(set) var items: [FileNode] = []

    init(limit: Int) {
        self.limit = max(1, limit)
        items.reserveCapacity(min(max(1, limit), 128))
    }

    static func isBetter(_ lhs: FileNode, than rhs: FileNode) -> Bool {
        if lhs.size != rhs.size { return lhs.size > rhs.size }
        return lhs.id < rhs.id
    }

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
        if file.size == worst.size && file.id > worst.id { return }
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
