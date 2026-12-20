import XCTest
import Foundation
import Darwin
@testable import DiskLensKit

private let insightsFixedNow = Date(timeIntervalSince1970: 1_800_000_000)
private let insightsDay: TimeInterval = 86_400

private func setInsightsModificationTime(_ path: String, to date: Date) {
    let seconds = Int(date.timeIntervalSince1970)
    let times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
    times.withUnsafeBufferPointer { buffer in
        _ = utimes(path, buffer.baseAddress)
    }
}

/// Builds a synthetic scan result in memory for insight tests.
private final class InsightTreeBuilder {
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

    private func addNode(name: String,
                         to parent: FileNode,
                         isDirectory: Bool,
                         isPackage: Bool = false,
                         size: UInt64,
                         modifiedAt: Date?) -> FileNode {
        var flags = isDirectory ? FileNodeFlags.directory : 0
        if isPackage { flags |= FileNodeFlags.package }
        let node = FileNode(id: nextID, name: name,
                            flags: flags,
                            errorCode: 0, depth: parent.depth + 1,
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
    func addDirectory(_ path: String, modifiedAt: Date? = nil) -> FileNode {
        let parts = path.split(separator: "/").map(String.init)
        var parent = root
        for (index, part) in parts.enumerated() {
            if let existing = existingChild(named: part, of: parent) {
                parent = existing
            } else {
                let date = index == parts.count - 1 ? modifiedAt : nil
                parent = addNode(name: part, to: parent, isDirectory: true,
                                 size: 0, modifiedAt: date)
            }
        }
        return parent
    }

    /// Adds a directory carrying `FileNodeFlags.package`, matching how the
    /// scanner marks `.app`, `.framework` and similar bundles.
    @discardableResult
    func addPackage(_ path: String, modifiedAt: Date? = nil) -> FileNode {
        let parts = path.split(separator: "/").map(String.init)
        precondition(!parts.isEmpty, "package path required")
        var parent = root
        for dir in parts.dropLast() {
            if let existing = existingChild(named: dir, of: parent) {
                parent = existing
            } else {
                parent = addNode(name: dir, to: parent, isDirectory: true,
                                 size: 0, modifiedAt: nil)
            }
        }
        if let existing = existingChild(named: parts.last!, of: parent) {
            return existing
        }
        return addNode(name: parts.last!, to: parent, isDirectory: true,
                       isPackage: true, size: 0, modifiedAt: modifiedAt)
    }

    @discardableResult
    func addFile(_ path: String, size: UInt64, modifiedAt: Date? = nil) -> FileNode {
        let parts = path.split(separator: "/").map(String.init)
        precondition(!parts.isEmpty, "file path required")
        var parent = root
        for dir in parts.dropLast() {
            if let existing = existingChild(named: dir, of: parent) {
                parent = existing
            } else {
                parent = addNode(name: dir, to: parent, isDirectory: true,
                                 size: 0, modifiedAt: nil)
            }
        }
        return addNode(name: parts.last!, to: parent, isDirectory: false,
                       size: size, modifiedAt: modifiedAt)
    }

    func result(displayName: String = "home") -> ScanResult {
        ScanResult(root: root, rootURL: rootURL, displayName: displayName, nodes: nodes,
                   createdAt: Date(), scanDuration: 0, skippedCount: 0,
                   scannedEntries: nodes.count, directoryCount: 1, volumePath: nil)
    }
}

final class FileInsightsTests: XCTestCase {

    // MARK: - Helpers

    private func scanSync(_ path: String, timeout: TimeInterval = 60) throws -> ScanResult {
        let expectation = expectation(description: "scan \(path)")
        var outcome: Result<ScanResult, Error>?
        let task = DiskScanTask.start(rootPath: path,
                                      displayName: URL(fileURLWithPath: path).lastPathComponent,
                                      options: ScanOptions(),
                                      progress: { _ in }) { result in
            outcome = result.mapError { $0 as Error }
            expectation.fulfill()
        }
        XCTAssertNotNil(task)
        wait(for: [expectation], timeout: timeout)
        return try XCTUnwrap(outcome).get()
    }

    // MARK: - Classification

    func testClassificationByNameAndNode() {
        XCTAssertEqual(FileCategory.classify(fileName: "Photo.HEIC"), .images)
        XCTAssertEqual(FileCategory.classify(fileName: "clip.M2TS"), .video)
        XCTAssertEqual(FileCategory.classify(fileName: "song.flac"), .audio)
        XCTAssertEqual(FileCategory.classify(fileName: "report.pdf"), .documents)
        XCTAssertEqual(FileCategory.classify(fileName: "main.swift"), .code)
        XCTAssertEqual(FileCategory.classify(fileName: "archive.tar.zst"), .archives)
        XCTAssertEqual(FileCategory.classify(fileName: "installer.DMG"), .diskImages)
        XCTAssertEqual(FileCategory.classify(fileName: "README"), .other)
        XCTAssertEqual(FileCategory.classify(fileName: ".bashrc"), .other)
        XCTAssertEqual(FileCategory.classify(fileName: "file."), .other)
        XCTAssertEqual(FileCategory.classify(fileName: "font.ttf"), .other)

        let builder = InsightTreeBuilder(path: "/Users/tester")
        let file = builder.addFile("photo.JPG", size: 100)
        let package = builder.addPackage("Safari.app")
        let directory = builder.addDirectory("Projects")
        XCTAssertEqual(FileCategory.classify(node: file), .images)
        XCTAssertEqual(FileCategory.classify(node: package), .applications)
        XCTAssertEqual(FileCategory.classify(node: directory), .other)

        for category in FileCategory.allCases {
            XCTAssertFalse(category.title.isEmpty, "title for \(category.rawValue)")
        }
    }

    // MARK: - Statistics

    func testStatisticsAggregationShareAndTopItems() throws {
        let builder = InsightTreeBuilder(path: "/Users/tester")
        let photo = builder.addFile("Pictures/photo.JPG", size: 1_000)
        let raw = builder.addFile("Pictures/raw.dng", size: 500)
        let zeroPhoto = builder.addFile("Pictures/zero.png", size: 0)
        let document = builder.addFile("Docs/report.pdf", size: 700)
        let code = builder.addFile("Code/main.swift", size: 300)
        let archive = builder.addFile("Downloads/backup.TAR.GZ", size: 2_000)
        let diskImage = builder.addFile("Downloads/installer.DMG", size: 400)
        let readme = builder.addFile("README", size: 100)
        let dotfile = builder.addFile("sub/.bashrc", size: 50)
        let video = builder.addFile("Movies/clip.mov", size: 900)
        let audio = builder.addFile("Music/song.flac", size: 250)
        builder.addDirectory("EmptyFolder")
        let safari = builder.addPackage("Applications/Safari.app")
        let safariBinary = builder.addFile("Applications/Safari.app/Contents/MacOS/Safari", size: 5_000)
        let safariIcon = builder.addFile("Applications/Safari.app/Contents/Resources/icon.png", size: 800)
        let result = builder.result()

        let stats = FileTypeAnalyzer.statistics(for: result)
        XCTAssertEqual(stats.totalBytes, 12_000)
        XCTAssertEqual(stats.totalBytes, result.totalAllocated)
        XCTAssertEqual(stats.totalItems, 11)
        XCTAssertEqual(stats.limitPerCategory, FileTypeAnalyzer.defaultLimitPerCategory)
        XCTAssertEqual(stats.breakdowns.map { $0.category },
                       [.applications, .archives, .images, .video, .documents,
                        .diskImages, .code, .audio, .other])
        XCTAssertEqual(stats.breakdowns.reduce(0.0) { $0 + $1.share }, 1.0, accuracy: 0.0001)

        let images = try XCTUnwrap(stats.breakdown(for: .images))
        XCTAssertEqual(images.bytes, 1_500)
        XCTAssertEqual(images.itemCount, 2)
        XCTAssertEqual(images.topItems.map { $0.id }, [photo.id, raw.id])
        XCTAssertEqual(images.share, 0.125, accuracy: 0.0001)
        XCTAssertEqual(stats.breakdown(for: .other)?.bytes, 150)
        XCTAssertEqual(stats.breakdown(for: .other)?.topItems.map { $0.id }, [readme.id, dotfile.id])
        XCTAssertEqual(stats.breakdown(for: .documents)?.topItems.first?.id, document.id)
        XCTAssertEqual(stats.breakdown(for: .code)?.topItems.first?.id, code.id)
        XCTAssertEqual(stats.breakdown(for: .archives)?.topItems.first?.id, archive.id)
        XCTAssertEqual(stats.breakdown(for: .diskImages)?.topItems.first?.id, diskImage.id)
        XCTAssertEqual(stats.breakdown(for: .video)?.topItems.first?.id, video.id)
        XCTAssertEqual(stats.breakdown(for: .audio)?.topItems.first?.id, audio.id)

        let applications = stats.breakdown(for: .applications)
        XCTAssertEqual(applications?.bytes, safari.size)
        XCTAssertEqual(applications?.itemCount, 1)
        XCTAssertTrue(applications?.topItems.first === safari)
        XCTAssertEqual(FileCategory.classify(node: safari), .applications)
        let allTopItems = stats.breakdowns.flatMap { $0.topItems }
        XCTAssertFalse(allTopItems.contains { $0 === safariBinary || $0 === safariIcon })
        XCTAssertFalse(allTopItems.contains { $0 === zeroPhoto })

        let repeated = FileTypeAnalyzer.statistics(for: result)
        XCTAssertEqual(repeated.breakdowns.map { $0.category },
                       stats.breakdowns.map { $0.category })
        XCTAssertEqual(repeated.breakdowns.flatMap { $0.topItems.map { $0.id } },
                       stats.breakdowns.flatMap { $0.topItems.map { $0.id } })

        XCTAssertTrue(result.remove(archive))
        let afterRemoval = FileTypeAnalyzer.statistics(for: result)
        XCTAssertNil(afterRemoval.breakdown(for: .archives))
        XCTAssertEqual(afterRemoval.totalBytes, 10_000)
        XCTAssertEqual(afterRemoval.totalItems, 10)
        XCTAssertEqual(afterRemoval.totalBytes, result.totalAllocated)
    }

    func testStatisticsLimitsOrderingAndEmptyResults() {
        let tieBuilder = InsightTreeBuilder(path: "/tmp/insight-ties")
        let firstTie = tieBuilder.addFile("b.unknown", size: 500)
        let secondTie = tieBuilder.addFile("a.unknown", size: 500)
        let bigger = tieBuilder.addFile("c.unknown", size: 900)
        let tieResult = tieBuilder.result()
        let limited = FileTypeAnalyzer.statistics(for: tieResult, limitPerCategory: 2)
        XCTAssertEqual(limited.breakdown(for: .other)?.topItems.map { $0.id },
                       [bigger.id, firstTie.id])
        XCTAssertFalse(limited.breakdown(for: .other)?.topItems.contains { $0 === secondTie } ?? true)
        XCTAssertEqual(limited.breakdown(for: .other)?.itemCount, 3)
        XCTAssertEqual(limited.limitPerCategory, 2)

        let unlimited = FileTypeAnalyzer.statistics(for: tieResult, limitPerCategory: 0)
        XCTAssertTrue(unlimited.breakdowns.allSatisfy { $0.topItems.isEmpty })
        XCTAssertEqual(unlimited.limitPerCategory, 0)
        XCTAssertEqual(unlimited.breakdown(for: .other)?.itemCount, 3)

        // Equal byte totals keep the fixed category order.
        let equalBuilder = InsightTreeBuilder(path: "/tmp/insight-equal")
        equalBuilder.addFile("a.pdf", size: 100)
        equalBuilder.addFile("b.png", size: 100)
        equalBuilder.addFile("c.zip", size: 100)
        let equal = FileTypeAnalyzer.statistics(for: equalBuilder.result())
        XCTAssertEqual(equal.breakdowns.map { $0.category }, [.images, .documents, .archives])

        let emptyStats = FileTypeAnalyzer.statistics(for: InsightTreeBuilder(path: "/tmp/insight-empty").result())
        XCTAssertTrue(emptyStats.isEmpty)
        XCTAssertEqual(emptyStats.totalBytes, 0)
        XCTAssertEqual(emptyStats.totalItems, 0)
        XCTAssertTrue(emptyStats.breakdowns.isEmpty)
    }

    // MARK: - Time filters

    func testTimeFilterBoundariesAndQueryResults() {
        let now = insightsFixedNow
        let oldTime = now.addingTimeInterval(-400 * insightsDay)
        let builder = InsightTreeBuilder(path: "/Users/tester")

        let recent7Boundary = builder.addFile("recent-7-boundary.png", size: 100,
                                              modifiedAt: now.addingTimeInterval(-7 * insightsDay))
        let recent7Inside = builder.addFile("recent-7-inside.png", size: 900,
                                            modifiedAt: now.addingTimeInterval(-(7 * insightsDay - 1)))
        let recent7Outside = builder.addFile("recent-8.png", size: 500,
                                             modifiedAt: now.addingTimeInterval(-(7 * insightsDay + 1)))
        let recent30Boundary = builder.addFile("recent-30.png", size: 200,
                                               modifiedAt: now.addingTimeInterval(-30 * insightsDay))
        let recent30Outside = builder.addFile("recent-31.png", size: 250,
                                              modifiedAt: now.addingTimeInterval(-(30 * insightsDay + 1)))
        let halfYearBoundary = builder.addFile("half-year-boundary.png", size: 300,
                                               modifiedAt: now.addingTimeInterval(-180 * insightsDay))
        let olderHalfYear = builder.addFile("older-half-year.png", size: 350,
                                            modifiedAt: now.addingTimeInterval(-(180 * insightsDay + 1)))
        let yearBoundary = builder.addFile("year-boundary.png", size: 400,
                                           modifiedAt: now.addingTimeInterval(-365 * insightsDay))
        let olderYear = builder.addFile("older-year.png", size: 110_000_000,
                                        modifiedAt: now.addingTimeInterval(-(365 * insightsDay + 1)))
        let largeExact = builder.addFile("large-exact.png", size: 100_000_000,
                                         modifiedAt: now.addingTimeInterval(-(365 * insightsDay + 2)))
        let largeRecent = builder.addFile("large-recent.png", size: 200_000_000,
                                          modifiedAt: now.addingTimeInterval(-10 * insightsDay))
        let noModification = builder.addFile("no-mtime.png", size: 120_000_000, modifiedAt: nil)
        let zeroOld = builder.addFile("zero-old.png", size: 0, modifiedAt: oldTime)
        let oldDirectory = builder.addDirectory("OldFolder", modifiedAt: oldTime)
        let removedOld = builder.addFile("removed-old.png", size: 120_000_000, modifiedAt: oldTime)
        let result = builder.result()
        XCTAssertTrue(result.remove(removedOld))

        XCTAssertTrue(FileTimeQuery.matches(recent7Boundary, filter: .recent7Days, now: now))
        XCTAssertFalse(FileTimeQuery.matches(recent7Outside, filter: .recent7Days, now: now))
        XCTAssertTrue(FileTimeQuery.matches(recent30Boundary, filter: .recent30Days, now: now))
        XCTAssertFalse(FileTimeQuery.matches(recent30Outside, filter: .recent30Days, now: now))
        XCTAssertFalse(FileTimeQuery.matches(halfYearBoundary, filter: .olderThan180Days, now: now))
        XCTAssertTrue(FileTimeQuery.matches(olderHalfYear, filter: .olderThan180Days, now: now))
        XCTAssertFalse(FileTimeQuery.matches(yearBoundary, filter: .olderThanOneYear, now: now))
        XCTAssertTrue(FileTimeQuery.matches(olderYear, filter: .olderThanOneYear, now: now))
        XCTAssertFalse(FileTimeQuery.matches(largeExact, filter: .largeAndOld, now: now))
        XCTAssertTrue(FileTimeQuery.matches(olderYear, filter: .largeAndOld, now: now))
        XCTAssertTrue(FileTimeQuery.matches(largeExact, filter: .largeAndOld, now: now,
                                            largeFileMinimumSize: 99_000_000))
        XCTAssertFalse(FileTimeQuery.matches(noModification, filter: .recent30Days, now: now))
        XCTAssertFalse(FileTimeQuery.matches(zeroOld, filter: .olderThanOneYear, now: now))
        XCTAssertFalse(FileTimeQuery.matches(oldDirectory, filter: .olderThanOneYear, now: now))
        XCTAssertFalse(FileTimeQuery.matches(removedOld, filter: .olderThanOneYear, now: now))

        let recent7 = FileTimeQuery.files(.recent7Days, in: result, now: now)
        XCTAssertEqual(recent7.files.map { $0.id }, [recent7Inside.id, recent7Boundary.id])
        XCTAssertEqual(recent7.totalBytes, 1_000)
        XCTAssertEqual(recent7.totalCount, 2)
        XCTAssertFalse(recent7.isTruncated)

        let recent30 = FileTimeQuery.files(.recent30Days, in: result, now: now)
        XCTAssertEqual(recent30.files.map { $0.id },
                       [largeRecent.id, recent7Inside.id, recent7Outside.id,
                        recent30Boundary.id, recent7Boundary.id])
        XCTAssertEqual(recent30.totalBytes, 200_001_700)
        XCTAssertEqual(recent30.totalCount, 5)

        let olderHalf = FileTimeQuery.files(.olderThan180Days, in: result, now: now)
        XCTAssertEqual(olderHalf.files.map { $0.id },
                       [olderYear.id, largeExact.id, yearBoundary.id, olderHalfYear.id])
        XCTAssertEqual(olderHalf.totalBytes, 210_000_750)
        XCTAssertEqual(olderHalf.totalCount, 4)

        let olderYearResult = FileTimeQuery.files(.olderThanOneYear, in: result, now: now)
        XCTAssertEqual(olderYearResult.files.map { $0.id }, [olderYear.id, largeExact.id])
        XCTAssertEqual(olderYearResult.totalBytes, 210_000_000)
        XCTAssertEqual(olderYearResult.totalCount, 2)

        let largeAndOld = FileTimeQuery.files(.largeAndOld, in: result, now: now)
        XCTAssertEqual(largeAndOld.files.map { $0.id }, [olderYear.id])
        XCTAssertEqual(largeAndOld.totalBytes, 110_000_000)
        XCTAssertEqual(largeAndOld.totalCount, 1)

        let limited = FileTimeQuery.files(.olderThan180Days, in: result, now: now, limit: 1)
        XCTAssertEqual(limited.files.map { $0.id }, [olderYear.id])
        XCTAssertEqual(limited.totalBytes, 210_000_750)
        XCTAssertEqual(limited.totalCount, 4)
        XCTAssertTrue(limited.isTruncated)

        let zeroLimit = FileTimeQuery.files(.olderThan180Days, in: result, now: now, limit: 0)
        XCTAssertTrue(zeroLimit.files.isEmpty)
        XCTAssertEqual(zeroLimit.totalBytes, 210_000_750)
        XCTAssertEqual(zeroLimit.totalCount, 4)
        XCTAssertTrue(zeroLimit.isTruncated)

        let repeated = FileTimeQuery.files(.olderThan180Days, in: result, now: now)
        XCTAssertEqual(repeated.files.map { $0.id }, olderHalf.files.map { $0.id })

        XCTAssertTrue(result.remove(largeExact))
        let afterRemoval = FileTimeQuery.files(.olderThanOneYear, in: result, now: now)
        XCTAssertEqual(afterRemoval.files.map { $0.id }, [olderYear.id])
        XCTAssertEqual(afterRemoval.totalBytes, 110_000_000)
        XCTAssertEqual(afterRemoval.totalCount, 1)
    }

    func testTimeQueryTieBreakAndTruncation() {
        let now = insightsFixedNow
        let oldTime = now.addingTimeInterval(-400 * insightsDay)
        let tieBuilder = InsightTreeBuilder(path: "/tmp/time-ties")
        let firstTie = tieBuilder.addFile("b.bin", size: 500, modifiedAt: oldTime)
        let secondTie = tieBuilder.addFile("a.bin", size: 500, modifiedAt: oldTime)
        let bigger = tieBuilder.addFile("c.bin", size: 600, modifiedAt: oldTime)
        let tieResult = FileTimeQuery.files(.olderThanOneYear, in: tieBuilder.result(),
                                           now: now, limit: 2)
        XCTAssertEqual(tieResult.files.map { $0.id }, [bigger.id, firstTie.id])
        XCTAssertFalse(tieResult.files.contains { $0 === secondTie })
        XCTAssertEqual(tieResult.totalBytes, 1_600)
        XCTAssertEqual(tieResult.totalCount, 3)
        XCTAssertTrue(tieResult.isTruncated)
    }

    // MARK: - Real fixture scan

    func testFixtureScanInsights() throws {
        let now = Date()
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("disklens-insights-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default
        let app = root.appendingPathComponent("Demo.app", isDirectory: true)
        let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
        let pictures = root.appendingPathComponent("Pictures", isDirectory: true)
        let codeDir = root.appendingPathComponent("Code", isDirectory: true)
        let movies = root.appendingPathComponent("Movies", isDirectory: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        try fm.createDirectory(at: pictures, withIntermediateDirectories: true)
        try fm.createDirectory(at: codeDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: movies, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let recentPhoto = root.appendingPathComponent("Pictures/recent.jpg")
        let codeFile = root.appendingPathComponent("Code/main.swift")
        let oldMovie = root.appendingPathComponent("Movies/old.mov")
        let infoPlist = app.appendingPathComponent("Contents/Info.plist")
        let icon = resources.appendingPathComponent("icon.png")
        let zeroFile = root.appendingPathComponent("zero.txt")
        try Data(count: 4_096).write(to: recentPhoto)
        try Data(count: 1_024).write(to: codeFile)
        try Data(count: 8_192).write(to: oldMovie)
        try Data(count: 512).write(to: infoPlist)
        try Data(count: 2_048).write(to: icon)
        try Data(count: 0).write(to: zeroFile)
        setInsightsModificationTime(recentPhoto.path, to: now)
        setInsightsModificationTime(codeFile.path, to: now.addingTimeInterval(-2 * insightsDay))
        setInsightsModificationTime(oldMovie.path, to: now.addingTimeInterval(-400 * insightsDay))
        setInsightsModificationTime(infoPlist.path, to: now.addingTimeInterval(-500 * insightsDay))
        setInsightsModificationTime(icon.path, to: now.addingTimeInterval(-400 * insightsDay))
        setInsightsModificationTime(pictures.path, to: now.addingTimeInterval(-400 * insightsDay))

        let result = try scanSync(root.path)
        let appNode = try XCTUnwrap(result.node(atPath: app.path))
        let recentPhotoNode = try XCTUnwrap(result.node(atPath: recentPhoto.path))
        let codeFileNode = try XCTUnwrap(result.node(atPath: codeFile.path))
        let oldMovieNode = try XCTUnwrap(result.node(atPath: oldMovie.path))
        let infoNode = try XCTUnwrap(result.node(atPath: infoPlist.path))
        let iconNode = try XCTUnwrap(result.node(atPath: icon.path))

        let stats = FileTypeAnalyzer.statistics(for: result)
        XCTAssertEqual(stats.totalBytes, result.totalAllocated)
        XCTAssertEqual(stats.totalItems, 4)
        let applications = try XCTUnwrap(stats.breakdown(for: .applications))
        XCTAssertEqual(applications.bytes, appNode.size)
        XCTAssertEqual(applications.itemCount, 1)
        XCTAssertTrue(applications.topItems.first === appNode)
        XCTAssertEqual(stats.breakdown(for: .images)?.topItems.map { $0.id }, [recentPhotoNode.id])
        XCTAssertEqual(stats.breakdown(for: .video)?.topItems.map { $0.id }, [oldMovieNode.id])
        XCTAssertEqual(stats.breakdown(for: .code)?.topItems.map { $0.id }, [codeFileNode.id])
        XCTAssertNil(stats.breakdown(for: .other))

        let recent = FileTimeQuery.files(.recent7Days, in: result, now: now)
        XCTAssertEqual(Set(recent.files.map { $0.name }), Set(["recent.jpg", "main.swift"]))
        XCTAssertEqual(recent.totalCount, 2)

        let old = FileTimeQuery.files(.olderThanOneYear, in: result, now: now)
        XCTAssertEqual(Set(old.files.map { $0.name }), Set(["old.mov", "Info.plist", "icon.png"]))
        XCTAssertEqual(old.totalCount, 3)
        XCTAssertEqual(old.totalBytes, oldMovieNode.size + infoNode.size + iconNode.size)
        XCTAssertTrue(FileTimeQuery.files(.largeAndOld, in: result, now: now).files.isEmpty)

        XCTAssertTrue(result.remove(appNode))
        let afterRemoval = FileTypeAnalyzer.statistics(for: result)
        XCTAssertNil(afterRemoval.breakdown(for: .applications))
        XCTAssertEqual(afterRemoval.totalBytes, result.totalAllocated)
        XCTAssertEqual(afterRemoval.totalItems, 3)
        let oldAfterRemoval = FileTimeQuery.files(.olderThanOneYear, in: result, now: now)
        XCTAssertEqual(oldAfterRemoval.files.map { $0.id }, [oldMovieNode.id])
        XCTAssertEqual(oldAfterRemoval.totalCount, 1)
    }
}
