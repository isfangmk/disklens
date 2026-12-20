import XCTest
import Foundation
import Darwin
@testable import DiskLensKit

/// Builds a synthetic scan result in memory for snapshot and coverage tests.
private final class SnapshotTreeBuilder {
    let rootURL: URL
    let root: FileNode
    private(set) var nodes: [FileNode?] = []
    private var nextID = 1

    init(path: String) {
        let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        rootURL = url
        root = FileNode(id: 0, name: url.lastPathComponent.isEmpty ? "home" : url.lastPathComponent,
                        flags: FileNodeFlags.directory, errorCode: 0, depth: 0,
                        logicalSize: 0, allocatedSize: 0, fileCount: 0,
                        ownLogicalSize: 0, ownAllocatedSize: 0,
                        parent: nil, rootURL: url)
        nodes = [root]
    }

    private func existingChild(named name: String, of parent: FileNode) -> FileNode? {
        parent.children.first { $0.name == name }
    }

    private func addNode(name: String, to parent: FileNode, isDirectory: Bool,
                         size: UInt64, modifiedAt: Date?, errorCode: UInt32 = 0) -> FileNode {
        var flags = isDirectory ? FileNodeFlags.directory : 0
        if errorCode != 0 { flags |= FileNodeFlags.error }
        let node = FileNode(id: nextID, name: name,
                            flags: flags,
                            errorCode: errorCode, depth: parent.depth + 1,
                            logicalSize: isDirectory ? 0 : size,
                            allocatedSize: isDirectory ? 0 : size,
                            fileCount: isDirectory ? 0 : 1,
                            ownLogicalSize: isDirectory ? 0 : size,
                            ownAllocatedSize: isDirectory ? 0 : size,
                            parent: parent, rootURL: nil, modifiedAt: modifiedAt)
        nextID += 1
        nodes.append(node)
        parent.attach(node)
        if !isDirectory {
            var ancestor: FileNode? = parent
            while let current = ancestor {
                current.logicalSize += size
                current.allocatedSize += size
                current.fileCount += 1
                ancestor = current.parent
            }
        }
        return node
    }

    @discardableResult
    func addDirectory(_ path: String, modifiedAt: Date? = nil, errorCode: UInt32 = 0) -> FileNode {
        let parts = path.split(separator: "/").map(String.init)
        var parent = root
        for (index, part) in parts.enumerated() {
            if let existing = existingChild(named: part, of: parent) {
                parent = existing
            } else {
                let date = index == parts.count - 1 ? modifiedAt : nil
                let code = index == parts.count - 1 ? errorCode : 0
                parent = addNode(name: part, to: parent, isDirectory: true, size: 0,
                                 modifiedAt: date, errorCode: code)
            }
        }
        return parent
    }

    @discardableResult
    func addFile(_ path: String, size: UInt64, modifiedAt: Date? = nil,
                 errorCode: UInt32 = 0) -> FileNode {
        let parts = path.split(separator: "/").map(String.init)
        precondition(!parts.isEmpty, "file path required")
        var parent = root
        for dir in parts.dropLast() {
            if let existing = existingChild(named: dir, of: parent) {
                parent = existing
            } else {
                parent = addNode(name: dir, to: parent, isDirectory: true, size: 0, modifiedAt: nil)
            }
        }
        return addNode(name: parts.last!, to: parent, isDirectory: false, size: size,
                       modifiedAt: modifiedAt, errorCode: errorCode)
    }

    func result(displayName: String = "home", createdAt: Date = Date(),
                skippedCount: Int = 0) -> ScanResult {
        ScanResult(root: root, rootURL: rootURL, displayName: displayName, nodes: nodes,
                   createdAt: createdAt, scanDuration: 0, skippedCount: skippedCount,
                   scannedEntries: nodes.count, directoryCount: 1, volumePath: nil)
    }
}

private func snapshotCalendarDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}

final class ScanSnapshotTests: XCTestCase {

    // MARK: - Formatting

    func testSignedFormattingAndTimestamps() {
        XCTAssertEqual(CountFormat.string(-1_234), "-1,234")
        XCTAssertEqual(SignedByteFormat.string(0), "0 B")
        XCTAssertEqual(SignedByteFormat.string(1_500), "+1.5 KB")
        XCTAssertEqual(SignedByteFormat.string(-1_500), "-1.5 KB")
        XCTAssertTrue(SignedByteFormat.string(Int64.min).hasPrefix("-"))
        XCTAssertEqual(SignedCountFormat.string(0), "0")
        XCTAssertEqual(SignedCountFormat.string(1_234), "+1,234")
        XCTAssertEqual(SignedCountFormat.string(-1_234), "-1,234")
        XCTAssertTrue(SignedCountFormat.string(Int.min).hasPrefix("-"))

        let now = snapshotCalendarDate(2026, 12, 19)
        XCTAssertEqual(DateFormat.timestamp(now, now: now), "今天 12:00")
        XCTAssertEqual(DateFormat.timestamp(now.addingTimeInterval(-3_600), now: now), "今天 11:00")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        XCTAssertEqual(DateFormat.timestamp(yesterday, now: now), "昨天 12:00")
        XCTAssertEqual(DateFormat.timestamp(snapshotCalendarDate(2026, 3, 5), now: now), "3月5日 12:00")
        XCTAssertEqual(DateFormat.timestamp(snapshotCalendarDate(2025, 12, 31), now: now),
                       "2025年12月31日 12:00")
    }

    // MARK: - Snapshot capture

    func testSnapshotCaptureTotalsCategoriesAndLimits() {
        let builder = SnapshotTreeBuilder(path: "/tmp/disklens-snapshot-root")
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_100)
        let t3 = Date(timeIntervalSince1970: 1_700_000_200)
        let created = Date(timeIntervalSince1970: 1_700_000_300)
        builder.addFile("Docs/report.pdf", size: 300, modifiedAt: t1)
        builder.addFile("Media/photo.jpg", size: 500, modifiedAt: t2)
        builder.addFile("Media/raw.bin", size: 200)
        builder.addFile("Media/Sub/tiny.txt", size: 40, modifiedAt: t3)
        builder.addFile("Nested/Deep/large/data.iso", size: 4_000, modifiedAt: t3)
        builder.addDirectory("Empty")
        let result = builder.result(displayName: "Snapshot Home", createdAt: created, skippedCount: 7)

        let snapshotID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let snapshot = ScanSnapshot.capture(from: result,
                                            createdAt: created,
                                            id: snapshotID,
                                            directoryMinimumSize: 1_000,
                                            directoryLimit: 30,
                                            largestFileLimit: 200)
        XCTAssertEqual(snapshot.id, snapshotID)
        XCTAssertEqual(snapshot.formatVersion, ScanSnapshot.currentFormatVersion)
        XCTAssertEqual(snapshot.createdAt, created)
        XCTAssertEqual(snapshot.rootPath, builder.rootURL.path)
        XCTAssertEqual(snapshot.displayName, "Snapshot Home")
        XCTAssertEqual(snapshot.totalAllocated, result.totalAllocated)
        XCTAssertEqual(snapshot.totalLogical, result.totalLogical)
        XCTAssertEqual(snapshot.totalAllocated, 5_040)
        XCTAssertEqual(snapshot.fileCount, result.fileCount)
        XCTAssertEqual(snapshot.directoryCount, result.directoryCount)
        XCTAssertEqual(snapshot.skippedCount, 7)

        XCTAssertEqual(snapshot.categories.map { $0.category },
                       [.images, .documents, .diskImages, .other])
        XCTAssertEqual(snapshot.categories.map { $0.bytes }, [500, 340, 4_000, 200])
        XCTAssertEqual(snapshot.categories.map { $0.itemCount }, [1, 2, 1, 1])

        XCTAssertEqual(snapshot.directories.map { $0.path },
                       ["Docs", "Empty", "Media", "Nested", "Nested/Deep", "Nested/Deep/large"])
        XCTAssertEqual(snapshot.directories.first(where: { $0.path == "Media" })?.allocatedSize, 740)
        XCTAssertEqual(snapshot.directories.first(where: { $0.path == "Media" })?.fileCount, 3)
        XCTAssertFalse(snapshot.directories.contains(where: { $0.path == "Media/Sub" }))
        XCTAssertFalse(snapshot.directoriesTruncated)

        XCTAssertEqual(snapshot.largestFiles.map { $0.path },
                       ["Nested/Deep/large/data.iso", "Media/photo.jpg", "Docs/report.pdf",
                        "Media/raw.bin", "Media/Sub/tiny.txt"])
        XCTAssertEqual(snapshot.largestFiles.first?.allocatedSize, 4_000)
        XCTAssertEqual(snapshot.largestFiles.first?.modifiedAt, t3)
        XCTAssertFalse(snapshot.filesTruncated)

        let limited = ScanSnapshot.capture(from: result,
                                           directoryMinimumSize: 1_000,
                                           directoryLimit: 3,
                                           largestFileLimit: 2)
        XCTAssertEqual(limited.directories.map { $0.path }, ["Docs", "Media", "Nested"])
        XCTAssertTrue(limited.directoriesTruncated)
        XCTAssertEqual(limited.largestFiles.map { $0.path },
                       ["Nested/Deep/large/data.iso", "Media/photo.jpg"])
        XCTAssertTrue(limited.filesTruncated)

        let prioritized = ScanSnapshot.capture(from: result,
                                               directoryMinimumSize: 1_000,
                                               directoryLimit: 5,
                                               largestFileLimit: 2)
        XCTAssertEqual(prioritized.directories.map { $0.path },
                       ["Docs", "Empty", "Media", "Nested", "Nested/Deep"])
        XCTAssertTrue(prioritized.directoriesTruncated)

        let depthOneFit = ScanSnapshot.capture(from: result,
                                               directoryMinimumSize: 1_000,
                                               directoryLimit: 4,
                                               largestFileLimit: 2)
        XCTAssertEqual(depthOneFit.directories.map { $0.path },
                       ["Docs", "Empty", "Media", "Nested"])
        XCTAssertTrue(depthOneFit.directoriesTruncated)

        let emptyLists = ScanSnapshot.capture(from: result,
                                              directoryMinimumSize: 1_000,
                                              directoryLimit: 0,
                                              largestFileLimit: 0)
        XCTAssertTrue(emptyLists.directories.isEmpty)
        XCTAssertTrue(emptyLists.largestFiles.isEmpty)
        XCTAssertTrue(emptyLists.directoriesTruncated)
        XCTAssertTrue(emptyLists.filesTruncated)

        let emptyBuilder = SnapshotTreeBuilder(path: "/tmp/disklens-snapshot-empty")
        let emptySnapshot = ScanSnapshot.capture(from: emptyBuilder.result(createdAt: created),
                                                 directoryMinimumSize: 1_000)
        XCTAssertTrue(emptySnapshot.categories.isEmpty)
        XCTAssertTrue(emptySnapshot.directories.isEmpty)
        XCTAssertTrue(emptySnapshot.largestFiles.isEmpty)
        XCTAssertFalse(emptySnapshot.directoriesTruncated)
        XCTAssertFalse(emptySnapshot.filesTruncated)
        XCTAssertEqual(emptySnapshot.createdAt, created)
    }

    // MARK: - Snapshot comparison

    private func makeSnapshot(root: String, total: UInt64, files: Int, dirs: Int,
                             categories: [SnapshotCategory],
                             directories: [SnapshotDirectory],
                             largestFiles: [SnapshotFile],
                             at date: Date) -> ScanSnapshot {
        ScanSnapshot(createdAt: date, rootPath: root, displayName: "home",
                     totalAllocated: total, totalLogical: total, fileCount: files,
                     directoryCount: dirs, skippedCount: 0, categories: categories,
                     directories: directories, largestFiles: largestFiles,
                     directoriesTruncated: false, filesTruncated: false)
    }

    func testComparisonDeltasOrderingAndRootFlag() {
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_100)

        let previous = makeSnapshot(
            root: "/data", total: 1_000, files: 10, dirs: 3,
            categories: [SnapshotCategory(category: .images, bytes: 300, itemCount: 1),
                         SnapshotCategory(category: .documents, bytes: 700, itemCount: 2)],
            directories: [SnapshotDirectory(path: "Docs", allocatedSize: 400, fileCount: 2),
                          SnapshotDirectory(path: "Media", allocatedSize: 500, fileCount: 3),
                          SnapshotDirectory(path: "Old", allocatedSize: 100, fileCount: 1),
                          SnapshotDirectory(path: "Stable", allocatedSize: 50, fileCount: 1)],
            largestFiles: [SnapshotFile(path: "a.bin", allocatedSize: 600, modifiedAt: t1),
                           SnapshotFile(path: "b.bin", allocatedSize: 400, modifiedAt: t1),
                           SnapshotFile(path: "d.bin", allocatedSize: 50, modifiedAt: t1),
                           SnapshotFile(path: "same.bin", allocatedSize: 80, modifiedAt: t1)],
            at: t1)

        let current = makeSnapshot(
            root: "/data", total: 1_600, files: 13, dirs: 4,
            categories: [SnapshotCategory(category: .images, bytes: 500, itemCount: 2),
                         SnapshotCategory(category: .documents, bytes: 600, itemCount: 2),
                         SnapshotCategory(category: .code, bytes: 500, itemCount: 1)],
            directories: [SnapshotDirectory(path: "Docs", allocatedSize: 650, fileCount: 2),
                          SnapshotDirectory(path: "Media", allocatedSize: 300, fileCount: 2),
                          SnapshotDirectory(path: "New", allocatedSize: 350, fileCount: 1),
                          SnapshotDirectory(path: "Stable", allocatedSize: 50, fileCount: 1)],
            largestFiles: [SnapshotFile(path: "a.bin", allocatedSize: 900, modifiedAt: t2),
                           SnapshotFile(path: "b.bin", allocatedSize: 100, modifiedAt: t2),
                           SnapshotFile(path: "c.bin", allocatedSize: 200, modifiedAt: t2),
                           SnapshotFile(path: "same.bin", allocatedSize: 80, modifiedAt: t2)],
            at: t2)

        let comparison = SnapshotComparator.compare(previous: previous, current: current,
                                                    folderLimit: 2, fileLimit: 2)
        XCTAssertEqual(comparison.totalDelta, 600)
        XCTAssertEqual(comparison.fileCountDelta, 3)
        XCTAssertEqual(comparison.directoryCountDelta, 1)
        XCTAssertTrue(comparison.isSameRoot)
        XCTAssertTrue(comparison.hasChanges)

        XCTAssertEqual(comparison.categoryDeltas.map { $0.category }, [.code, .images, .documents])
        XCTAssertEqual(comparison.categoryDeltas.map { $0.delta }, [500, 200, -100])
        XCTAssertEqual(comparison.categoryDeltas.first?.previousBytes, 0)

        XCTAssertEqual(comparison.folderIncreases.map { $0.path }, ["New", "Docs"])
        XCTAssertEqual(comparison.folderIncreases.map { $0.delta }, [350, 250])
        XCTAssertEqual(comparison.folderIncreases.first?.isAdded, true)
        XCTAssertEqual(comparison.folderIncreases.first?.isApproximate, true)
        XCTAssertEqual(comparison.folderIncreases.last?.isApproximate, false)
        XCTAssertEqual(comparison.folderDecreases.map { $0.path }, ["Media", "Old"])
        XCTAssertEqual(comparison.folderDecreases.map { $0.delta }, [-200, -100])
        XCTAssertEqual(comparison.folderDecreases.last?.isRemoved, true)

        XCTAssertEqual(comparison.fileIncreases.map { $0.path }, ["a.bin", "c.bin"])
        XCTAssertEqual(comparison.fileIncreases.map { $0.delta }, [300, 200])
        XCTAssertEqual(comparison.fileIncreases.last?.isAdded, true)
        XCTAssertEqual(comparison.fileDecreases.map { $0.path }, ["b.bin", "d.bin"])
        XCTAssertEqual(comparison.fileDecreases.map { $0.delta }, [-300, -50])
        XCTAssertEqual(comparison.fileDecreases.first?.modifiedAt, t2)
        XCTAssertEqual(comparison.fileDecreases.last?.modifiedAt, t1)
        XCTAssertEqual(comparison.fileDecreases.last?.isRemoved, true)

        let identical = SnapshotComparator.compare(previous: previous, current: previous)
        XCTAssertFalse(identical.hasChanges)
        XCTAssertEqual(identical.totalDelta, 0)
        XCTAssertTrue(identical.folderIncreases.isEmpty)
        XCTAssertTrue(identical.folderDecreases.isEmpty)
        XCTAssertTrue(identical.fileIncreases.isEmpty)
        XCTAssertTrue(identical.fileDecreases.isEmpty)
        XCTAssertTrue(identical.categoryDeltas.allSatisfy { $0.delta == 0 })

        let otherRoot = makeSnapshot(root: "/other", total: 1_600, files: 13, dirs: 4,
                                     categories: current.categories,
                                     directories: current.directories,
                                     largestFiles: current.largestFiles, at: t2)
        let crossRoot = SnapshotComparator.compare(previous: previous, current: otherRoot)
        XCTAssertFalse(crossRoot.isSameRoot)
        XCTAssertEqual(crossRoot.totalDelta, 600)

        let huge = makeSnapshot(root: "/data", total: UInt64.max, files: 0, dirs: 0,
                                categories: [], directories: [], largestFiles: [], at: t1)
        let zero = makeSnapshot(root: "/data", total: 0, files: 0, dirs: 0,
                                categories: [], directories: [], largestFiles: [], at: t2)
        XCTAssertEqual(SnapshotComparator.compare(previous: huge, current: zero).totalDelta, Int64.min)
        XCTAssertEqual(SnapshotComparator.compare(previous: zero, current: huge).totalDelta, Int64.max)
    }

    // MARK: - Snapshot store

    func testStoreRoundTripRetentionDeleteAndCorruptFiles() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("disklens-snapshot-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertTrue(SnapshotStore.defaultDirectoryURL().path
            .hasSuffix("Library/Application Support/DiskLens/Snapshots"))

        let store = SnapshotStore(directoryURL: directory, retentionLimit: 2)
        let rootA = "/tmp/disklens-root-a"
        let rootB = "/tmp/disklens-root-b"
        let base = Date(timeIntervalSince1970: 1_800_000_000)

        func makeSnapshot(root: String, total: UInt64, at date: Date,
                          tagged: Bool = false) -> ScanSnapshot {
            ScanSnapshot(createdAt: date, rootPath: root, displayName: "home",
                         totalAllocated: total, totalLogical: total, fileCount: 2,
                         directoryCount: 1, skippedCount: 1,
                         categories: [SnapshotCategory(category: .documents, bytes: total, itemCount: 2)],
                         directories: tagged ? [SnapshotDirectory(path: "Docs", allocatedSize: total, fileCount: 2)] : [],
                         largestFiles: tagged ? [SnapshotFile(path: "Docs/report.pdf", allocatedSize: total, modifiedAt: date)] : [],
                         directoriesTruncated: false, filesTruncated: false)
        }

        XCTAssertEqual(SnapshotStore.defaultRetentionLimit, 1)
        let defaultStore = SnapshotStore(directoryURL: directory.appendingPathComponent("last-only",
                                                                                      isDirectory: true))
        try defaultStore.save(makeSnapshot(root: rootA, total: 10, at: base))
        try defaultStore.save(makeSnapshot(root: rootA, total: 20, at: base.addingTimeInterval(1)))
        XCTAssertEqual(defaultStore.snapshots(forRootPath: rootA).map { $0.totalAllocated }, [20])

        let first = makeSnapshot(root: rootA, total: 100, at: base)
        let second = makeSnapshot(root: rootA, total: 200, at: base.addingTimeInterval(1))
        let third = makeSnapshot(root: rootA, total: 300, at: base.addingTimeInterval(2), tagged: true)
        try store.save(first)
        try store.save(second)
        try store.save(third)

        let listA = store.snapshots(forRootPath: rootA)
        XCTAssertEqual(listA.count, 2)
        XCTAssertEqual(listA.map { $0.totalAllocated }, [300, 200])
        XCTAssertEqual(listA.first, third)
        XCTAssertEqual(listA.last, second)
        XCTAssertEqual(store.snapshots(forRootPath: rootA + "/").count, 2)
        let storedFiles = try FileManager.default.contentsOfDirectory(at: directory,
                                                                      includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "json" }
        XCTAssertEqual(storedFiles.count, 2)

        let other = makeSnapshot(root: rootB, total: 400, at: base.addingTimeInterval(3))
        try store.save(other)
        XCTAssertEqual(store.snapshots(forRootPath: rootA).count, 2)
        XCTAssertEqual(store.snapshots(forRootPath: rootB).map { $0.totalAllocated }, [400])

        let bad = ScanSnapshot(formatVersion: 2, createdAt: base, rootPath: rootA,
                               displayName: "future", totalAllocated: 0, totalLogical: 0,
                               fileCount: 0, directoryCount: 0, skippedCount: 0,
                               categories: [], directories: [], largestFiles: [],
                               directoriesTruncated: false, filesTruncated: false)
        XCTAssertThrowsError(try store.save(bad)) { error in
            guard case SnapshotStoreError.unsupportedFormat(let version) = error else {
                XCTFail("unexpected error: \(error)")
                return
            }
            XCTAssertEqual(version, 2)
        }

        try Data("not json".utf8).write(to: directory.appendingPathComponent("corrupt.json"))
        let futureJSON: [String: Any] = [
            "id": UUID().uuidString, "formatVersion": 99,
            "createdAt": "2026-12-20T00:00:00.000Z", "rootPath": rootA,
            "displayName": "future", "totalAllocated": 999, "totalLogical": 999,
            "fileCount": 0, "directoryCount": 0, "skippedCount": 0,
            "categories": [Any](), "directories": [Any](), "largestFiles": [Any](),
            "directoriesTruncated": false, "filesTruncated": false
        ]
        let futureData = try JSONSerialization.data(withJSONObject: futureJSON)
        try futureData.write(to: directory.appendingPathComponent("future.json"))
        XCTAssertEqual(store.snapshots(forRootPath: rootA).map { $0.totalAllocated }, [300, 200])

        let storedPrefix = storedFiles[0].lastPathComponent
            .split(separator: "-").prefix(2).joined(separator: "-") + "-"
        let prefixedCorrupt = directory.appendingPathComponent("\(storedPrefix)9999999999999-deadbeef.json")
        try Data("{broken".utf8).write(to: prefixedCorrupt)
        let prefixedFuture = directory.appendingPathComponent("\(storedPrefix)9999999999998-badf00d0.json")
        try futureData.write(to: prefixedFuture)
        XCTAssertEqual(store.snapshots(forRootPath: rootA).map { $0.totalAllocated }, [300, 200])
        try FileManager.default.removeItem(at: prefixedCorrupt)
        try FileManager.default.removeItem(at: prefixedFuture)

        try store.delete(second)
        XCTAssertEqual(store.snapshots(forRootPath: rootA).map { $0.totalAllocated }, [300])
        try store.deleteAll(forRootPath: rootB)
        XCTAssertTrue(store.snapshots(forRootPath: rootB).isEmpty)
        XCTAssertEqual(store.snapshots(forRootPath: rootA).count, 1)

        let subSecondDirectory = directory.appendingPathComponent("subsecond", isDirectory: true)
        let subSecondStore = SnapshotStore(directoryURL: subSecondDirectory, retentionLimit: 5)
        let early = makeSnapshot(root: rootA, total: 2, at: base.addingTimeInterval(0.100))
        let late = makeSnapshot(root: rootA, total: 1, at: base.addingTimeInterval(0.900))
        try subSecondStore.save(late)
        try subSecondStore.save(early)
        try subSecondStore.save(makeSnapshot(root: rootA, total: 3, at: base.addingTimeInterval(0.500)))
        XCTAssertEqual(subSecondStore.snapshots(forRootPath: rootA).map { $0.totalAllocated }, [1, 3, 2])
    }

    // MARK: - Coverage

    func testCoverageClassificationAndSamples() {
        let builder = SnapshotTreeBuilder(path: "/tmp/disklens-coverage")
        builder.addFile("Docs/ok.txt", size: 10)
        builder.addDirectory("Private", errorCode: UInt32(EACCES))
        builder.addDirectory("Group", errorCode: UInt32(EPERM))
        builder.addDirectory("Docs/Gone", errorCode: UInt32(ENOENT))
        builder.addDirectory("IO", errorCode: UInt32(EIO))
        builder.addDirectory("Mem", errorCode: UInt32(ENOMEM))
        builder.addDirectory("Deprecated/Legacy", errorCode: 999)
        let result = builder.result(skippedCount: 9)
        let coverage = ScanCoverage.analyze(result, sampleLimit: 3)

        XCTAssertEqual(coverage.skippedCount, 9)
        XCTAssertEqual(coverage.locatedCount, 6)
        XCTAssertEqual(coverage.permissionDeniedCount, 2)
        XCTAssertEqual(coverage.notFoundCount, 1)
        XCTAssertEqual(coverage.inputOutputCount, 1)
        XCTAssertEqual(coverage.outOfMemoryCount, 1)
        XCTAssertEqual(coverage.otherCount, 1)
        XCTAssertEqual(coverage.unlocatedCount, 3)
        XCTAssertEqual(coverage.issueCount, 9)
        XCTAssertFalse(coverage.isComplete)
        XCTAssertTrue(coverage.hasLocatedIssues)

        XCTAssertEqual(coverage.sampleLimit, 3)
        XCTAssertEqual(coverage.samples.map { $0.relativePath }, ["Group", "IO", "Mem"])
        XCTAssertEqual(coverage.samples.map { $0.reason }, [.permissionDenied, .inputOutput, .outOfMemory])
        XCTAssertEqual(coverage.samples.first?.errorCode, UInt32(EPERM))
        XCTAssertEqual(coverage.samples.first?.path,
                       builder.rootURL.appendingPathComponent("Group").path)
        XCTAssertEqual(coverage.samples.first?.isDirectory, true)

        let allSamples = ScanCoverage.analyze(result, sampleLimit: 20)
        XCTAssertEqual(allSamples.samples.count, 6)
        XCTAssertEqual(allSamples.samples.last?.relativePath, "Docs/Gone")
        XCTAssertEqual(ScanCoverage.analyze(result, sampleLimit: 0).samples.count, 0)

        let complete = ScanCoverage.analyze(SnapshotTreeBuilder(path: "/tmp/disklens-coverage-ok")
            .result(displayName: "ok"))
        XCTAssertTrue(complete.isComplete)
        XCTAssertEqual(complete.issueCount, 0)
        XCTAssertEqual(complete.locatedCount, 0)
        XCTAssertEqual(complete.unlocatedCount, 0)
        XCTAssertTrue(complete.samples.isEmpty)

        let unlocatedOnly = ScanCoverage.analyze(
            SnapshotTreeBuilder(path: "/tmp/disklens-coverage-unlocated").result(skippedCount: 4))
        XCTAssertEqual(unlocatedOnly.locatedCount, 0)
        XCTAssertEqual(unlocatedOnly.unlocatedCount, 4)
        XCTAssertEqual(unlocatedOnly.issueCount, 4)
        XCTAssertFalse(unlocatedOnly.hasLocatedIssues)
        XCTAssertFalse(unlocatedOnly.isComplete)
        XCTAssertTrue(unlocatedOnly.samples.isEmpty)

        let mismatchBuilder = SnapshotTreeBuilder(path: "/tmp/disklens-coverage-mismatch")
        mismatchBuilder.addDirectory("Blocked", errorCode: UInt32(EACCES))
        let locatedMoreThanSkipped = ScanCoverage.analyze(mismatchBuilder.result(), sampleLimit: 5)
        XCTAssertEqual(locatedMoreThanSkipped.locatedCount, 1)
        XCTAssertEqual(locatedMoreThanSkipped.unlocatedCount, 0)
        XCTAssertEqual(locatedMoreThanSkipped.issueCount, 1)

        XCTAssertEqual(ScanCoverage.reason(for: UInt32(EACCES)), .permissionDenied)
        XCTAssertEqual(ScanCoverage.reason(for: UInt32(EPERM)), .permissionDenied)
        XCTAssertEqual(ScanCoverage.reason(for: UInt32(ENOENT)), .notFound)
        XCTAssertEqual(ScanCoverage.reason(for: UInt32(EIO)), .inputOutput)
        XCTAssertEqual(ScanCoverage.reason(for: UInt32(ENOMEM)), .outOfMemory)
        XCTAssertEqual(ScanCoverage.reason(for: 123456), .other)
    }
}
