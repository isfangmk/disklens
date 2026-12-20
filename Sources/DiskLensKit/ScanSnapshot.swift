import Foundation

// MARK: - Snapshot model

/// One metadata-only snapshot of a completed scan.
///
/// A snapshot deliberately stores far less than a `ScanResult`: totals, type
/// totals, directory aggregates above a size threshold and the largest files.
/// It never contains file contents, and loading or comparing snapshots makes no
/// filesystem calls outside the snapshot directory.
public struct ScanSnapshot: Codable, Equatable, Identifiable {
    /// Bumped when the persisted shape changes. Older or newer files are
    /// ignored by `SnapshotStore` instead of failing the whole load.
    public static let currentFormatVersion = 1
    public static let defaultDirectoryMinimumSize: UInt64 = 100_000
    public static let defaultDirectoryLimit = 5_000
    public static let defaultLargestFileLimit = 200

    public let id: UUID
    public let formatVersion: Int
    /// Scan start time, matching `ScanResult.createdAt`.
    public let createdAt: Date
    public let rootPath: String
    public let displayName: String
    public let totalAllocated: UInt64
    public let totalLogical: UInt64
    public let fileCount: Int
    public let directoryCount: Int
    public let skippedCount: Int
    /// Non-empty categories in fixed declaration order.
    public let categories: [SnapshotCategory]
    /// Directories at depth 1 or with at least the capture threshold, ordered
    /// by path. The list may be capped by `directoryLimit`.
    public let directories: [SnapshotDirectory]
    /// Largest live files by allocated size, capped at the capture limit.
    public let largestFiles: [SnapshotFile]
    public let directoriesTruncated: Bool
    public let filesTruncated: Bool

    public init(id: UUID = UUID(),
                formatVersion: Int = ScanSnapshot.currentFormatVersion,
                createdAt: Date,
                rootPath: String,
                displayName: String,
                totalAllocated: UInt64,
                totalLogical: UInt64,
                fileCount: Int,
                directoryCount: Int,
                skippedCount: Int,
                categories: [SnapshotCategory],
                directories: [SnapshotDirectory],
                largestFiles: [SnapshotFile],
                directoriesTruncated: Bool,
                filesTruncated: Bool) {
        self.id = id
        self.formatVersion = formatVersion
        self.createdAt = createdAt
        self.rootPath = rootPath
        self.displayName = displayName
        self.totalAllocated = totalAllocated
        self.totalLogical = totalLogical
        self.fileCount = fileCount
        self.directoryCount = directoryCount
        self.skippedCount = skippedCount
        self.categories = categories
        self.directories = directories
        self.largestFiles = largestFiles
        self.directoriesTruncated = directoriesTruncated
        self.filesTruncated = filesTruncated
    }

    /// Captures a snapshot from the metadata already present in `result`.
    ///
    /// The directory list always includes depth-1 directories (largest first
    /// when the cap is smaller than their count), then fills the remaining
    /// slots with the largest nested directories at or above
    /// `directoryMinimumSize`, capped at `directoryLimit` (0 keeps none). The
    /// largest-file list is capped at `largestFileLimit` (0 keeps none). Both
    /// truncation flags let the UI be explicit about comparison coverage.
    public static func capture(from result: ScanResult,
                               createdAt: Date? = nil,
                               id: UUID = UUID(),
                               directoryMinimumSize: UInt64 = defaultDirectoryMinimumSize,
                               directoryLimit: Int = defaultDirectoryLimit,
                               largestFileLimit: Int = defaultLargestFileLimit) -> ScanSnapshot {
        let stats = FileTypeAnalyzer.statistics(for: result, limitPerCategory: 0)
        let categories = stats.breakdowns
            .map { SnapshotCategory(category: $0.category, bytes: $0.bytes, itemCount: $0.itemCount) }
            .sorted { snapshotCategoryOrder($0.category) < snapshotCategoryOrder($1.category) }

        var depthOne: [SnapshotDirectory] = []
        var nested: [SnapshotDirectory] = []
        var eligibleFiles = 0
        for case let node? in result.nodes {
            guard !node.isRemoved else { continue }
            if node.isDirectory {
                guard node !== result.root else { continue }
                if node.depth == 1 {
                    depthOne.append(SnapshotDirectory(path: node.relativePath,
                                                      allocatedSize: node.size,
                                                      fileCount: node.fileCount))
                } else if node.size >= directoryMinimumSize {
                    nested.append(SnapshotDirectory(path: node.relativePath,
                                                    allocatedSize: node.size,
                                                    fileCount: node.fileCount))
                }
            } else if node.size > 0 {
                eligibleFiles += 1
            }
        }

        func largestFirst(_ lhs: SnapshotDirectory, _ rhs: SnapshotDirectory) -> Bool {
            if lhs.allocatedSize != rhs.allocatedSize { return lhs.allocatedSize > rhs.allocatedSize }
            return lhs.path < rhs.path
        }
        let directoryCap = max(0, directoryLimit)
        // Depth-1 directories are always covered (largest first when the cap
        // is smaller than their count); remaining slots go to the largest
        // nested directories above the threshold.
        let keptDepthOne = Array(depthOne.sorted(by: largestFirst).prefix(directoryCap))
        let keptNested = Array(nested.sorted(by: largestFirst)
            .prefix(directoryCap - keptDepthOne.count))
        let directoriesTruncated = depthOne.count > keptDepthOne.count || nested.count > keptNested.count
        let directories = (keptDepthOne + keptNested).sorted { $0.path < $1.path }

        let fileCap = max(0, largestFileLimit)
        let files = result.largestFiles(limit: fileCap).map { node in
            SnapshotFile(path: node.relativePath,
                         allocatedSize: node.size,
                         modifiedAt: node.modifiedAt)
        }
        let filesTruncated = eligibleFiles > files.count

        return ScanSnapshot(id: id,
                            createdAt: createdAt ?? result.createdAt,
                            rootPath: result.rootURL.standardizedFileURL.path,
                            displayName: result.displayName,
                            totalAllocated: result.totalAllocated,
                            totalLogical: result.totalLogical,
                            fileCount: result.fileCount,
                            directoryCount: result.directoryCount,
                            skippedCount: result.skippedCount,
                            categories: categories,
                            directories: directories,
                            largestFiles: files,
                            directoriesTruncated: directoriesTruncated,
                            filesTruncated: filesTruncated)
    }
}

public struct SnapshotCategory: Codable, Equatable, Identifiable {
    public let category: FileCategory
    public let bytes: UInt64
    public let itemCount: Int

    public var id: FileCategory { category }

    public init(category: FileCategory, bytes: UInt64, itemCount: Int) {
        self.category = category
        self.bytes = bytes
        self.itemCount = itemCount
    }
}

public struct SnapshotDirectory: Codable, Equatable, Identifiable {
    /// Path relative to the scan root, using `/` separators.
    public let path: String
    public let allocatedSize: UInt64
    public let fileCount: Int

    public var id: String { path }

    public init(path: String, allocatedSize: UInt64, fileCount: Int) {
        self.path = path
        self.allocatedSize = allocatedSize
        self.fileCount = fileCount
    }
}

public struct SnapshotFile: Codable, Equatable, Identifiable {
    /// Path relative to the scan root, using `/` separators.
    public let path: String
    public let allocatedSize: UInt64
    public let modifiedAt: Date?

    public var id: String { path }

    public init(path: String, allocatedSize: UInt64, modifiedAt: Date?) {
        self.path = path
        self.allocatedSize = allocatedSize
        self.modifiedAt = modifiedAt
    }
}

// MARK: - Comparison

public struct SnapshotCategoryDelta: Identifiable, Equatable {
    public let category: FileCategory
    public let previousBytes: UInt64
    public let currentBytes: UInt64

    public var id: FileCategory { category }
    public var title: String { category.title }
    public var delta: Int64 { signedDelta(current: currentBytes, previous: previousBytes) }

    public init(category: FileCategory, previousBytes: UInt64, currentBytes: UInt64) {
        self.category = category
        self.previousBytes = previousBytes
        self.currentBytes = currentBytes
    }
}

/// A folder that grew or shrank between two snapshots.
///
/// A missing side means the path was below the snapshot directory threshold or
/// no longer exists; the UI labels those rows as approximate rather than
/// claiming an exact creation/deletion.
public struct SnapshotFolderDelta: Identifiable, Equatable {
    public let path: String
    public let previousSize: UInt64?
    public let currentSize: UInt64?

    public var id: String { path }
    public var delta: Int64 { signedDelta(current: currentSize ?? 0, previous: previousSize ?? 0) }
    public var isAdded: Bool { previousSize == nil && currentSize != nil }
    public var isRemoved: Bool { previousSize != nil && currentSize == nil }
    public var isApproximate: Bool { isAdded || isRemoved }

    public init(path: String, previousSize: UInt64?, currentSize: UInt64?) {
        self.path = path
        self.previousSize = previousSize
        self.currentSize = currentSize
    }
}

/// A file from the largest-file lists that grew, shrank, appeared or dropped
/// below the snapshot's top-file cutoff.
public struct SnapshotFileDelta: Identifiable, Equatable {
    public let path: String
    public let previousSize: UInt64?
    public let currentSize: UInt64?
    public let modifiedAt: Date?

    public var id: String { path }
    public var delta: Int64 { signedDelta(current: currentSize ?? 0, previous: previousSize ?? 0) }
    public var isAdded: Bool { previousSize == nil && currentSize != nil }
    public var isRemoved: Bool { previousSize != nil && currentSize == nil }

    public init(path: String, previousSize: UInt64?, currentSize: UInt64?, modifiedAt: Date?) {
        self.path = path
        self.previousSize = previousSize
        self.currentSize = currentSize
        self.modifiedAt = modifiedAt
    }
}

public struct SnapshotComparison {
    public let previous: ScanSnapshot
    public let current: ScanSnapshot
    public let totalDelta: Int64
    public let fileCountDelta: Int
    public let directoryCountDelta: Int
    /// All categories that contributed bytes in either snapshot, ordered by
    /// absolute change descending, then fixed category order.
    public let categoryDeltas: [SnapshotCategoryDelta]
    public let folderIncreases: [SnapshotFolderDelta]
    public let folderDecreases: [SnapshotFolderDelta]
    public let fileIncreases: [SnapshotFileDelta]
    public let fileDecreases: [SnapshotFileDelta]
    public let isSameRoot: Bool

    public var hasChanges: Bool {
        totalDelta != 0 || fileCountDelta != 0 || directoryCountDelta != 0
            || categoryDeltas.contains { $0.delta != 0 }
            || !folderIncreases.isEmpty || !folderDecreases.isEmpty
            || !fileIncreases.isEmpty || !fileDecreases.isEmpty
    }

    public init(previous: ScanSnapshot,
                current: ScanSnapshot,
                totalDelta: Int64,
                fileCountDelta: Int,
                directoryCountDelta: Int,
                categoryDeltas: [SnapshotCategoryDelta],
                folderIncreases: [SnapshotFolderDelta],
                folderDecreases: [SnapshotFolderDelta],
                fileIncreases: [SnapshotFileDelta],
                fileDecreases: [SnapshotFileDelta],
                isSameRoot: Bool) {
        self.previous = previous
        self.current = current
        self.totalDelta = totalDelta
        self.fileCountDelta = fileCountDelta
        self.directoryCountDelta = directoryCountDelta
        self.categoryDeltas = categoryDeltas
        self.folderIncreases = folderIncreases
        self.folderDecreases = folderDecreases
        self.fileIncreases = fileIncreases
        self.fileDecreases = fileDecreases
        self.isSameRoot = isSameRoot
    }
}

public enum SnapshotComparator {
    public static let defaultFolderLimit = 8
    public static let defaultFileLimit = 8

    /// Compares two snapshots. The caller normally compares the same root;
    /// `isSameRoot` is exposed so the UI can warn instead of presenting
    /// unrelated totals as a delta.
    public static func compare(previous: ScanSnapshot,
                               current: ScanSnapshot,
                               folderLimit: Int = defaultFolderLimit,
                               fileLimit: Int = defaultFileLimit) -> SnapshotComparison {
        let previousCategories = Dictionary(previous.categories.map { ($0.category, $0.bytes) },
                                             uniquingKeysWith: { first, _ in first })
        let currentCategories = Dictionary(current.categories.map { ($0.category, $0.bytes) },
                                           uniquingKeysWith: { first, _ in first })
        var categoryDeltas: [SnapshotCategoryDelta] = []
        for category in FileCategory.allCases {
            let previousBytes = previousCategories[category] ?? 0
            let currentBytes = currentCategories[category] ?? 0
            guard previousBytes > 0 || currentBytes > 0 else { continue }
            categoryDeltas.append(SnapshotCategoryDelta(category: category,
                                                        previousBytes: previousBytes,
                                                        currentBytes: currentBytes))
        }
        categoryDeltas.sort { lhs, rhs in
            let lhsMagnitude = snapshotMagnitude(lhs.delta)
            let rhsMagnitude = snapshotMagnitude(rhs.delta)
            if lhsMagnitude != rhsMagnitude { return lhsMagnitude > rhsMagnitude }
            return snapshotCategoryOrder(lhs.category) < snapshotCategoryOrder(rhs.category)
        }

        let previousDirectories = Dictionary(previous.directories.map { ($0.path, $0) },
                                              uniquingKeysWith: { first, _ in first })
        let currentDirectories = Dictionary(current.directories.map { ($0.path, $0) },
                                             uniquingKeysWith: { first, _ in first })
        let allDirectoryPaths = Set(previousDirectories.keys).union(currentDirectories.keys)
        var folderIncreases: [SnapshotFolderDelta] = []
        var folderDecreases: [SnapshotFolderDelta] = []
        for path in allDirectoryPaths {
            let previousSize = previousDirectories[path]?.allocatedSize
            let currentSize = currentDirectories[path]?.allocatedSize
            let delta = signedDelta(current: currentSize ?? 0, previous: previousSize ?? 0)
            guard delta != 0 else { continue }
            let item = SnapshotFolderDelta(path: path,
                                           previousSize: previousSize,
                                           currentSize: currentSize)
            if delta > 0 {
                folderIncreases.append(item)
            } else {
                folderDecreases.append(item)
            }
        }
        folderIncreases.sort { lhs, rhs in
            if lhs.delta != rhs.delta { return lhs.delta > rhs.delta }
            return lhs.path < rhs.path
        }
        folderDecreases.sort { lhs, rhs in
            if lhs.delta != rhs.delta { return lhs.delta < rhs.delta }
            return lhs.path < rhs.path
        }

        let previousFiles = Dictionary(previous.largestFiles.map { ($0.path, $0) },
                                        uniquingKeysWith: { first, _ in first })
        let currentFiles = Dictionary(current.largestFiles.map { ($0.path, $0) },
                                       uniquingKeysWith: { first, _ in first })
        let allFilePaths = Set(previousFiles.keys).union(currentFiles.keys)
        var fileIncreases: [SnapshotFileDelta] = []
        var fileDecreases: [SnapshotFileDelta] = []
        for path in allFilePaths {
            let previousFile = previousFiles[path]
            let currentFile = currentFiles[path]
            let previousSize = previousFile?.allocatedSize
            let currentSize = currentFile?.allocatedSize
            let delta = signedDelta(current: currentSize ?? 0, previous: previousSize ?? 0)
            guard delta != 0 else { continue }
            let item = SnapshotFileDelta(path: path,
                                         previousSize: previousSize,
                                         currentSize: currentSize,
                                         modifiedAt: currentFile?.modifiedAt ?? previousFile?.modifiedAt)
            if delta > 0 {
                fileIncreases.append(item)
            } else {
                fileDecreases.append(item)
            }
        }
        fileIncreases.sort { lhs, rhs in
            if lhs.delta != rhs.delta { return lhs.delta > rhs.delta }
            return lhs.path < rhs.path
        }
        fileDecreases.sort { lhs, rhs in
            if lhs.delta != rhs.delta { return lhs.delta < rhs.delta }
            return lhs.path < rhs.path
        }

        let cap = max(0, folderLimit)
        let fileCap = max(0, fileLimit)
        return SnapshotComparison(previous: previous,
                                  current: current,
                                  totalDelta: signedDelta(current: current.totalAllocated,
                                                          previous: previous.totalAllocated),
                                  fileCountDelta: current.fileCount - previous.fileCount,
                                  directoryCountDelta: current.directoryCount - previous.directoryCount,
                                  categoryDeltas: categoryDeltas,
                                  folderIncreases: Array(folderIncreases.prefix(cap)),
                                  folderDecreases: Array(folderDecreases.prefix(cap)),
                                  fileIncreases: Array(fileIncreases.prefix(fileCap)),
                                  fileDecreases: Array(fileDecreases.prefix(fileCap)),
                                  isSameRoot: current.rootPath == previous.rootPath)
    }
}

// MARK: - Persistence

public enum SnapshotStoreError: Error, LocalizedError {
    case unsupportedFormat(Int)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let version):
            return "不支持的快照格式版本：\(version)"
        }
    }
}

/// Stores one record per scan as a compact JSON file in a caller-provided
/// directory. The store keeps only the newest `retentionLimit` records per
/// root (default 1: the last scan) and ignores unreadable or incompatible
/// files rather than failing the whole list.
public final class SnapshotStore {
    /// Only the newest record (the last scan) is kept by default, so the next
    /// scan compares against the immediately preceding scan.
    public static let defaultRetentionLimit = 1

    public let directoryURL: URL
    public let retentionLimit: Int

    public init(directoryURL: URL, retentionLimit: Int = defaultRetentionLimit) {
        self.directoryURL = directoryURL
        self.retentionLimit = max(1, retentionLimit)
    }

    /// `~/Library/Application Support/DiskLens/Snapshots`. Resolved from
    /// `NSHomeDirectory()` so automation homes (HOME / CFFIXED_USER_HOME) stay
    /// isolated from the real user library.
    public static func defaultDirectoryURL() -> URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("DiskLens", isDirectory: true)
            .appendingPathComponent("Snapshots", isDirectory: true)
    }

    /// Saves a snapshot and prunes older ones for the same root.
    public func save(_ snapshot: ScanSnapshot) throws {
        guard snapshot.formatVersion == ScanSnapshot.currentFormatVersion else {
            throw SnapshotStoreError.unsupportedFormat(snapshot.formatVersion)
        }
        try FileManager.default.createDirectory(at: directoryURL,
                                                withIntermediateDirectories: true)
        let data = try SnapshotDateCoding.makeEncoder().encode(snapshot)
        try data.write(to: fileURL(for: snapshot), options: .atomic)
        try prune(forRootPath: snapshot.rootPath)
    }

    /// Snapshots for one root, newest first. Corrupt and incompatible files are
    /// skipped.
    public func snapshots(forRootPath path: String) -> [ScanSnapshot] {
        let target = URL(fileURLWithPath: path).standardizedFileURL
        let prefix = "snap-\(Self.pathHash(target.path))-"
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directoryURL,
                                                                      includingPropertiesForKeys: nil,
                                                                      options: [.skipsHiddenFiles]) else {
            return []
        }
        let decoder = SnapshotDateCoding.makeDecoder()
        var result: [ScanSnapshot] = []
        for url in urls where url.pathExtension.lowercased() == "json"
            && url.lastPathComponent.hasPrefix(prefix) {
            guard let data = try? Data(contentsOf: url),
                  let snapshot = try? decoder.decode(ScanSnapshot.self, from: data),
                  snapshot.formatVersion == ScanSnapshot.currentFormatVersion,
                  URL(fileURLWithPath: snapshot.rootPath).standardizedFileURL.path == target.path else {
                continue
            }
            result.append(snapshot)
        }
        result.sort { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        return result
    }

    public func delete(_ snapshot: ScanSnapshot) throws {
        let url = fileURL(for: snapshot)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func deleteAll(forRootPath path: String) throws {
        for url in snapshotFiles(forRootPath: path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Keeps the newest `retentionLimit` snapshots for one root. Ordering uses
    /// the millisecond timestamp embedded in each snapshot file name, so
    /// pruning never has to decode snapshot bodies.
    public func prune(forRootPath path: String) throws {
        let files = snapshotFiles(forRootPath: path)
        guard files.count > retentionLimit else { return }
        let prefixCount = Self.filePrefix(forRootPath: path).count
        let ordered = files.sorted { lhs, rhs in
            let lhsKey = Self.filenameOrderKey(lhs.lastPathComponent, prefixCount: prefixCount)
            let rhsKey = Self.filenameOrderKey(rhs.lastPathComponent, prefixCount: prefixCount)
            if lhsKey.millis != rhsKey.millis { return lhsKey.millis > rhsKey.millis }
            return lhsKey.tie > rhsKey.tie
        }
        for url in ordered.dropFirst(retentionLimit) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func snapshotFiles(forRootPath path: String) -> [URL] {
        let prefix = Self.filePrefix(forRootPath: path)
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directoryURL,
                                                                      includingPropertiesForKeys: nil,
                                                                      options: [.skipsHiddenFiles]) else {
            return []
        }
        return urls.filter { url in
            url.pathExtension.lowercased() == "json" && url.lastPathComponent.hasPrefix(prefix)
        }
    }

    private static func filePrefix(forRootPath path: String) -> String {
        "snap-\(pathHash(path))-"
    }

    /// Parses `<millis>-<shortID>.json` that follows the root hash prefix.
    private static func filenameOrderKey(_ fileName: String,
                                         prefixCount: Int) -> (millis: Int64, tie: String) {
        let rest = fileName.dropFirst(prefixCount)
        let components = rest.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let millis = components.first.flatMap { Int64($0) } ?? 0
        let tie = components.count > 1 ? String(components[1]) : ""
        return (millis, tie)
    }

    private func fileURL(for snapshot: ScanSnapshot) -> URL {
        let hash = Self.pathHash(snapshot.rootPath)
        let millis = Int64((snapshot.createdAt.timeIntervalSince1970 * 1000).rounded())
        let shortID = String(snapshot.id.uuidString.prefix(8)).lowercased()
        return directoryURL.appendingPathComponent("snap-\(hash)-\(millis)-\(shortID).json")
    }

    /// FNV-1a over the standardized root path. The hash only keeps filenames
    /// short and stable; the decoded rootPath is still the source of truth.
    private static func pathHash(_ path: String) -> String {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in standardized.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(hash, radix: 16)
    }
}

/// Snapshots are stored as JSON for human inspection, with millisecond
/// ISO-8601 timestamps so newest-first ordering survives a round trip even for
/// back-to-back scans. Decoding also accepts timestamps without fractions.
private enum SnapshotDateCoding {
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(string(from: date))
        }
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = date(from: raw) else {
                throw DecodingError.dataCorruptedError(in: container,
                                                       debugDescription: "Invalid snapshot timestamp: \(raw)")
            }
            return date
        }
        return decoder
    }

    private static func formatter(fractional: Bool) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = fractional
            ? [.withInternetDateTime, .withFractionalSeconds]
            : [.withInternetDateTime]
        return formatter
    }

    private static func string(from date: Date) -> String {
        formatter(fractional: true).string(from: date)
    }

    private static func date(from raw: String) -> Date? {
        formatter(fractional: true).date(from: raw) ?? formatter(fractional: false).date(from: raw)
    }
}

// MARK: - Helpers

private func snapshotCategoryOrder(_ category: FileCategory) -> Int {
    FileCategory.allCases.firstIndex(of: category) ?? FileCategory.allCases.count
}

private func snapshotMagnitude(_ value: Int64) -> UInt64 {
    value == Int64.min ? UInt64(Int64.max) + 1 : UInt64(value.magnitude)
}

private func signedDelta(current: UInt64, previous: UInt64) -> Int64 {
    if current >= previous {
        let difference = current - previous
        return difference > UInt64(Int64.max) ? Int64.max : Int64(difference)
    }
    let difference = previous - current
    return difference > UInt64(Int64.max) ? Int64.min : -Int64(difference)
}
