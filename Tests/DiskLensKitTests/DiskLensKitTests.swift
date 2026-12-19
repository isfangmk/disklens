import XCTest
import Foundation
import CoreGraphics
import Darwin
@testable import DiskLensKit

private let fixtureModificationDate = Date(timeIntervalSince1970: 1_700_000_000)

private func setModificationTime(_ path: String, to date: Date) {
    let seconds = Int(date.timeIntervalSince1970)
    let times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
    times.withUnsafeBufferPointer { buffer in
        _ = utimes(path, buffer.baseAddress)
    }
}

private func calendarDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}

final class DiskLensKitTests: XCTestCase {

    // MARK: - Helpers

    private func scanSync(_ path: String,
                          options: ScanOptions = ScanOptions(),
                          timeout: TimeInterval = 30) throws -> ScanResult {
        let expectation = expectation(description: "scan \(path)")
        var outcome: Result<ScanResult, Error>?
        let task = DiskScanTask.start(rootPath: path, displayName: URL(fileURLWithPath: path).lastPathComponent, options: options, progress: { _ in }) { result in
            outcome = result.mapError { $0 as Error }
            expectation.fulfill()
        }
        XCTAssertNotNil(task)
        wait(for: [expectation], timeout: timeout)
        return try XCTUnwrap(outcome).get()
    }

    private func makeFixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("disklens-tests-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("sub/deep"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("skipDir"), withIntermediateDirectories: true)

        func write(_ relative: String, bytes: Int, fill: UInt8 = 0x5A) throws {
            let url = root.appendingPathComponent(relative)
            var data = Data(count: bytes)
            if bytes > 0 { _ = data.withUnsafeMutableBytes { memset($0.baseAddress, Int32(fill), bytes) } }
            try data.write(to: url)
        }

        try write("a.bin", bytes: 10_000, fill: 1)
        try write("sub/b.bin", bytes: 25_000, fill: 2)
        try write("sub/deep/c.bin", bytes: 5_000, fill: 3)
        try write("empty.txt", bytes: 0)
        try write(".hidden", bytes: 123, fill: 4)
        try write("skipDir/ignored.bin", bytes: 40_000, fill: 5)
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("link").path,
                                 withDestinationPath: "a.bin")
        setModificationTime(root.appendingPathComponent("a.bin").path, to: fixtureModificationDate)
        setModificationTime(root.appendingPathComponent("sub").path,
                            to: fixtureModificationDate.addingTimeInterval(-3_600))
        setModificationTime(root.path, to: fixtureModificationDate)
        return root
    }

    /// A tree large enough that a scan cannot finish before the test cancels
    /// it, even on a fast machine.
    private func makeBusyFixture(directories: Int = 120, filesPerDirectory: Int = 60) throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("disklens-busy-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default
        for d in 0..<directories {
            let dir = root.appendingPathComponent("dir\(d)", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for f in 0..<filesPerDirectory {
                fm.createFile(atPath: dir.appendingPathComponent("f\(f)").path, contents: nil)
            }
        }
        return root
    }

    // MARK: - Formatting

    func testByteFormatting() {
        XCTAssertEqual(ByteFormat.string(0), "0 B")
        XCTAssertEqual(ByteFormat.string(999), "999 B")
        XCTAssertEqual(ByteFormat.string(1_000), "1 KB")
        XCTAssertEqual(ByteFormat.string(1_500), "1.5 KB")
        XCTAssertEqual(ByteFormat.string(12_340_000), "12.3 MB")
        XCTAssertEqual(ByteFormat.string(348_380_860), "348 MB")
        XCTAssertEqual(ByteFormat.string(1_234_567_890), "1.23 GB")
        XCTAssertEqual(ByteFormat.string(21_300_000_000), "21.3 GB")
        XCTAssertEqual(ByteFormat.string(245_107_195_904), "245 GB")
        XCTAssertEqual(ByteFormat.parts(21_300_000_000).unit, "GB")
    }

    func testCountAndDurationFormatting() {
        XCTAssertEqual(CountFormat.string(0), "0")
        XCTAssertEqual(CountFormat.string(999), "999")
        XCTAssertEqual(CountFormat.string(1000), "1,000")
        XCTAssertEqual(CountFormat.string(233639), "233,639")
        XCTAssertEqual(CountFormat.string(1_234_567), "1,234,567")
        XCTAssertEqual(DurationFormat.string(0.42), "0.42 秒")
        XCTAssertEqual(DurationFormat.string(1.84), "1.8 秒")
        XCTAssertEqual(DurationFormat.string(12.2), "12 秒")
        XCTAssertEqual(DurationFormat.string(72), "1 分 12 秒")
        let now = calendarDate(2026, 12, 19)
        XCTAssertEqual(DateFormat.shortDate(calendarDate(2026, 3, 5), now: now), "3月5日")
        XCTAssertEqual(DateFormat.shortDate(calendarDate(2025, 12, 31), now: now), "2025-12-31")
        XCTAssertEqual(DateFormat.shortDate(calendarDate(2025, 1, 5), now: now), "2025-01-05")
        XCTAssertEqual(DateFormat.shortDate(calendarDate(2026, 12, 19), now: now), "12月19日")
    }

    func testPercentageFormatting() {
        XCTAssertEqual(PercentageFormat.string(0), "0%")
        XCTAssertEqual(PercentageFormat.string(0.0004), "<0.1%")
        XCTAssertEqual(PercentageFormat.string(0.004), "0.40%")
        XCTAssertEqual(PercentageFormat.string(0.126), "13%")
        XCTAssertEqual(PercentageFormat.string(0.5), "50%")
    }

    // MARK: - Squarified treemap

    func testSquarifyCoversAreaWithoutOverlap() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 500)
        let values: [Double] = [6, 6, 4, 3, 2, 2, 1, 0, 0.5]
        let rects = TreemapLayoutEngine.squarify(values: values, in: bounds)
        XCTAssertEqual(rects.count, values.count)
        XCTAssertEqual(rects[7], .zero)

        let total = values.reduce(0, +)
        let boundsArea = Double(bounds.width * bounds.height)
        var areaSum = 0.0
        for (index, rect) in rects.enumerated() where values[index] > 0 {
            XCTAssertTrue(bounds.insetBy(dx: -0.01, dy: -0.01).contains(rect), "rect \(index) escaped bounds: \(rect)")
            XCTAssertGreaterThan(rect.width, 0)
            XCTAssertGreaterThan(rect.height, 0)
            let expected = boundsArea * values[index] / total
            XCTAssertEqual(Double(rect.width * rect.height), expected, accuracy: 0.5, "area mismatch for \(index)")
            areaSum += Double(rect.width * rect.height)
        }
        XCTAssertEqual(areaSum, boundsArea, accuracy: 0.5)

        for i in 0..<rects.count where values[i] > 0 {
            for j in (i + 1)..<rects.count where values[j] > 0 {
                let overlap = rects[i].intersection(rects[j])
                XCTAssertTrue(overlap.isNull || overlap.width < 0.01 || overlap.height < 0.01,
                              "rects \(i) and \(j) overlap: \(overlap)")
            }
        }
    }

    func testSquarifyHandlesEqualAndExtremeValues() {
        let rects = TreemapLayoutEngine.squarify(values: [100, 1, 1, 1], in: CGRect(x: 10, y: 20, width: 400, height: 300))
        XCTAssertEqual(rects.count, 4)
        XCTAssertEqual(Double(rects[0].width * rects[0].height), 400 * 300 * 100 / 103, accuracy: 600)
        let equal = TreemapLayoutEngine.squarify(values: [1, 1, 1, 1], in: CGRect(x: 0, y: 0, width: 100, height: 100))
        for rect in equal {
            XCTAssertEqual(Double(rect.width * rect.height), 2500, accuracy: 1.0)
        }
    }

    // MARK: - Scanner

    func testScanFixtureProducesAccurateTree() throws {
        let root = try makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }

        let skip = root.appendingPathComponent("skipDir").path
        let result = try scanSync(root.path, options: ScanOptions(skipPaths: [skip]))

        XCTAssertEqual(result.root.name, root.lastPathComponent)
        XCTAssertTrue(result.root.isDirectory)
        XCTAssertEqual(result.rootURL.path, root.path)

        let names = Set(result.root.children.map { $0.name })
        XCTAssertEqual(names, Set(["a.bin", "sub", "empty.txt", ".hidden", "link"]))
        XCTAssertFalse(names.contains("skipDir"))

        let a = try XCTUnwrap(result.root.children.first { $0.name == "a.bin" })
        let sub = try XCTUnwrap(result.root.children.first { $0.name == "sub" })
        let hidden = try XCTUnwrap(result.root.children.first { $0.name == ".hidden" })
        let link = try XCTUnwrap(result.root.children.first { $0.name == "link" })
        let empty = try XCTUnwrap(result.root.children.first { $0.name == "empty.txt" })

        XCTAssertEqual(a.logicalSize, 10_000)
        XCTAssertGreaterThanOrEqual(a.allocatedSize, 10_000)
        XCTAssertEqual(hidden.logicalSize, 123)
        XCTAssertEqual(empty.logicalSize, 0)
        XCTAssertTrue(hidden.isHidden)
        XCTAssertTrue(link.isSymlink)
        XCTAssertFalse(link.isDirectory)
        XCTAssertEqual(sub.logicalSize, 30_000)
        XCTAssertEqual(sub.children.count, 2)
        XCTAssertTrue(sub.hasReadError == false)

        let deep = try XCTUnwrap(sub.children.first { $0.name == "deep" })
        XCTAssertEqual(deep.logicalSize, 5_000)

        // Root totals equal the sum of all non-directory nodes (including symlink).
        var leafSum: UInt64 = 0
        for case let node? in result.nodes where !node.isDirectory { leafSum += node.logicalSize }
        XCTAssertEqual(result.root.logicalSize, UInt64(10_000 + 25_000 + 5_000 + 123) + link.logicalSize)
        XCTAssertEqual(result.root.logicalSize, leafSum)
        XCTAssertEqual(sub.logicalSize, UInt64(30_000))

        // Directory count includes root + sub + deep; files include b.bin, c.bin and link.
        XCTAssertEqual(result.directoryCount, 3)
        XCTAssertEqual(result.root.fileCount, 6)
        XCTAssertEqual(result.skippedCount, 0)

        // Modification times are requested in the same getattrlistbulk call
        // and match what utimes() set on disk.
        let aModified = try XCTUnwrap(a.modifiedAt)
        XCTAssertEqual(aModified.timeIntervalSince1970, fixtureModificationDate.timeIntervalSince1970, accuracy: 1.0)
        let subModified = try XCTUnwrap(sub.modifiedAt)
        XCTAssertEqual(subModified.timeIntervalSince1970,
                       fixtureModificationDate.addingTimeInterval(-3_600).timeIntervalSince1970,
                       accuracy: 1.0)
        let rootModified = try XCTUnwrap(result.root.modifiedAt)
        XCTAssertEqual(rootModified.timeIntervalSince1970, fixtureModificationDate.timeIntervalSince1970, accuracy: 1.0)
        XCTAssertNotNil(link.modifiedAt)
        let unavailableTime = FileNode(id: 4242, name: "no-time", flags: 0, errorCode: 0, depth: 1,
                                       logicalSize: 0, allocatedSize: 0, fileCount: 1,
                                       ownLogicalSize: 0, ownAllocatedSize: 0, parent: nil, rootURL: nil)
        XCTAssertNil(unavailableTime.modifiedAt)

        // URLs and path lookup.
        XCTAssertEqual(a.url.standardizedFileURL.path, root.appendingPathComponent("a.bin").path)
        XCTAssertEqual(deep.url.standardizedFileURL.path, root.appendingPathComponent("sub/deep").path)
        XCTAssertEqual(a.relativePath, "a.bin")
        XCTAssertEqual(deep.relativePath, "sub/deep")
        XCTAssertTrue(result.node(atPath: root.appendingPathComponent("sub/deep").path) === deep)
        XCTAssertNil(result.node(atPath: "/definitely/outside"))

        // Largest files and search.
        let largest = result.largestFiles(limit: 2)
        XCTAssertEqual(largest.map { $0.name }, ["b.bin", "a.bin"])
        XCTAssertEqual(result.search("bin").first?.name, "b.bin")
        XCTAssertTrue(result.search("   ").isEmpty)
        XCTAssertEqual(result.search("hidden").first?.name, ".hidden")

        // Node lookup table aligns with ids.
        for case let node? in result.nodes {
            XCTAssertTrue(result.node(id: node.id) === node)
        }
    }

    func testRemovingNodeUpdatesAncestorsAndQueries() throws {
        let root = try makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try scanSync(root.path)

        let sub = try XCTUnwrap(result.root.children.first { $0.name == "sub" })
        let beforeAllocated = result.root.allocatedSize
        let beforeFiles = result.root.fileCount
        let beforeDirs = result.directoryCount
        let subAllocated = sub.allocatedSize
        let deep = try XCTUnwrap(sub.children.first { $0.name == "deep" })

        XCTAssertFalse(result.remove(result.root))
        XCTAssertTrue(result.remove(sub))

        XCTAssertEqual(result.root.allocatedSize, beforeAllocated - subAllocated)
        XCTAssertEqual(result.root.fileCount, beforeFiles - 2)
        XCTAssertEqual(result.directoryCount, beforeDirs - 2)
        XCTAssertTrue(sub.isRemoved)
        XCTAssertTrue(deep.isRemoved)
        XCTAssertNil(result.node(id: sub.id))
        XCTAssertNil(result.node(id: deep.id))
        XCTAssertNil(result.root.children.first { $0.name == "sub" })
        XCTAssertFalse(result.search("b.bin").contains { $0 === sub })
        XCTAssertFalse(result.largestFiles(limit: 10).contains { $0 === deep })
        XCTAssertFalse(result.remove(sub))
    }

    func testRemovingForeignNodeIsRejected() throws {
        let root = try makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try scanSync(root.path)
        let second = try scanSync(root.path)
        let subInFirst = try XCTUnwrap(first.root.children.first { $0.name == "sub" })
        let subInSecond = try XCTUnwrap(second.root.children.first { $0.name == "sub" })
        let firstAllocated = first.root.allocatedSize
        let firstDirs = first.directoryCount
        let secondAllocated = second.root.allocatedSize
        let secondDirs = second.directoryCount

        // Ids restart at zero for every scan: nodes are bound to their result.
        XCTAssertFalse(first.remove(subInSecond))
        XCTAssertEqual(first.root.allocatedSize, firstAllocated)
        XCTAssertEqual(first.directoryCount, firstDirs)
        XCTAssertEqual(second.root.allocatedSize, secondAllocated)
        XCTAssertEqual(second.directoryCount, secondDirs)
        XCTAssertNotNil(second.node(id: subInFirst.id))

        XCTAssertFalse(second.remove(subInFirst))
        XCTAssertEqual(second.root.allocatedSize, secondAllocated)
        XCTAssertEqual(second.directoryCount, secondDirs)

        XCTAssertTrue(first.remove(subInFirst))
        XCTAssertTrue(subInFirst.isRemoved)
    }

    func testCancelReportsCancelled() throws {
        let busy = try makeBusyFixture()
        defer { try? FileManager.default.removeItem(at: busy) }
        let expectation = expectation(description: "cancel completes")
        var cancelled = false
        let task = DiskScanTask.start(rootPath: busy.path, displayName: "busy", progress: { _ in }) { result in
            if case .failure(.cancelled) = result { cancelled = true }
            expectation.fulfill()
        }
        XCTAssertNotNil(task)
        task?.cancel()
        wait(for: [expectation], timeout: 20)
        XCTAssertTrue(cancelled)
    }

    func testReleasingRunningTaskDoesNotBlock() throws {
        let busy = try makeBusyFixture()
        defer { try? FileManager.default.removeItem(at: busy) }
        let start = Date()
        var task: DiskScanTask? = DiskScanTask.start(rootPath: busy.path, displayName: "orphan", progress: { _ in }) { _ in }
        XCTAssertNotNil(task)
        task = nil
        XCTAssertNil(task)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5, "deinit must hand teardown to the reaper queue")

        let root = try makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try scanSync(root.path)
        XCTAssertEqual(result.root.children.count, 6)
    }

    func testLargestFilesAreScopedToFolder() throws {
        let root = try makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try scanSync(root.path, options: ScanOptions(skipPaths: [root.appendingPathComponent("skipDir").path]))
        let sub = try XCTUnwrap(result.root.children.first { $0.name == "sub" })
        let deep = try XCTUnwrap(sub.children.first { $0.name == "deep" })
        let a = try XCTUnwrap(result.root.children.first { $0.name == "a.bin" })

        XCTAssertEqual(result.largestFiles(in: sub).map { $0.name }, ["b.bin", "c.bin"])
        XCTAssertEqual(result.largestFiles(in: sub, limit: 1).map { $0.name }, ["b.bin"])
        XCTAssertEqual(result.largestFiles(in: deep).map { $0.name }, ["c.bin"])
        XCTAssertTrue(result.largestFiles(in: a).isEmpty)
        XCTAssertTrue(result.largestFiles(in: sub, limit: 0).isEmpty)
        XCTAssertEqual(result.largestFiles(in: result.root).map { $0.name }, result.largestFiles().map { $0.name })
        XCTAssertFalse(result.largestFiles(includeHidden: false).contains { $0.name == ".hidden" })

        XCTAssertTrue(result.remove(sub))
        XCTAssertTrue(result.largestFiles(in: sub).isEmpty)
        XCTAssertFalse(result.largestFiles().contains { $0.name == "b.bin" || $0.name == "c.bin" })
    }

    func testLargestFilesHeapMatchesFullSort() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("disklens-topk-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 240 files with only 7 distinct sizes create many ties on allocated
        // size, exercising the localized name tie-break in the heap.
        for i in 0..<240 {
            let bytes = ((i * 37) % 7 + 1) * 4096
            try Data(count: bytes).write(to: root.appendingPathComponent(String(format: "f%03d.bin", i)))
        }
        for i in 0..<12 {
            try Data(count: (i + 1) * 8192).write(to: nested.appendingPathComponent("n\(i).bin"))
        }
        try Data(count: 100_000).write(to: root.appendingPathComponent(".hidden-big"))
        try Data(count: 0).write(to: root.appendingPathComponent("zero.bin"))

        let result = try scanSync(root.path)

        func bruteForce(_ folder: FileNode, limit: Int, includeHidden: Bool) -> [FileNode] {
            var files: [FileNode] = []
            func walk(_ node: FileNode) {
                for child in node.children where !child.isRemoved {
                    if child.isDirectory {
                        walk(child)
                    } else if child.size > 0 && (includeHidden || !child.isHidden) {
                        files.append(child)
                    }
                }
            }
            walk(folder)
            files.sort { lhs, rhs in
                if lhs.size != rhs.size { return lhs.size > rhs.size }
                let order = lhs.name.localizedStandardCompare(rhs.name)
                if order != .orderedSame { return order == .orderedAscending }
                return lhs.id < rhs.id
            }
            return Array(files.prefix(limit))
        }

        for limit in [1, 5, 25, 100, 253, 400] {
            let got = result.largestFiles(in: result.root, limit: limit)
            let expected = bruteForce(result.root, limit: limit, includeHidden: true)
            XCTAssertEqual(got.map { $0.id }, expected.map { $0.id }, "limit \(limit)")
        }
        XCTAssertEqual(result.largestFiles(in: result.root, limit: 400).count, 253)
        XCTAssertTrue(result.largestFiles(in: result.root, limit: 400).allSatisfy { !$0.isDirectory && $0.size > 0 })
        XCTAssertEqual(result.largestFiles(in: result.root, limit: 400, includeHidden: false).map { $0.id },
                       bruteForce(result.root, limit: 400, includeHidden: false).map { $0.id })
        XCTAssertFalse(result.largestFiles(in: result.root, limit: 400, includeHidden: false).contains { $0.name == ".hidden-big" })
        XCTAssertEqual(result.largestFiles(in: result.root, limit: 5, includeHidden: false).first?.name, "n11.bin")
        XCTAssertEqual(result.largestFiles(in: result.root, limit: 5).first?.name, ".hidden-big")
        let nestedNode = try XCTUnwrap(result.node(atPath: nested.path))
        XCTAssertEqual(result.largestFiles(in: nestedNode, limit: 50).map { $0.id },
                       bruteForce(nestedNode, limit: 50, includeHidden: true).map { $0.id })
        XCTAssertEqual(result.largestFiles(in: nestedNode, limit: 50).count, 12)
        XCTAssertTrue(result.largestFiles(in: result.root, limit: 0).isEmpty)
    }

    func testSearchIsScopedToFolder() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("disklens-search-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default
        let album = root.appendingPathComponent("album", isDirectory: true)
        let nested = album.appendingPathComponent("nested", isDirectory: true)
        let chinese = root.appendingPathComponent("子目录", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try fm.createDirectory(at: chinese, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try Data(count: 20_480).write(to: root.appendingPathComponent("Photo.PNG"))
        try Data(count: 12_288).write(to: root.appendingPathComponent("photo-copy.png"))
        try Data(count: 24_576).write(to: root.appendingPathComponent("报告-2026.pdf"))
        try Data(count: 4_096).write(to: root.appendingPathComponent("other.txt"))
        try Data(count: 3_072).write(to: root.appendingPathComponent("café.txt"))
        try Data(count: 3_072).write(to: root.appendingPathComponent("cafe.txt"))
        try Data(count: 8_192).write(to: album.appendingPathComponent("photo-small.png"))
        try Data(count: 16_384).write(to: nested.appendingPathComponent("PHOTO-RAW.dng"))
        try Data(count: 10_240).write(to: chinese.appendingPathComponent("报告备份.pdf"))

        let result = try scanSync(root.path)
        let albumNode = try XCTUnwrap(result.node(atPath: album.path))
        let nestedNode = try XCTUnwrap(result.node(atPath: nested.path))
        let chineseNode = try XCTUnwrap(result.node(atPath: chinese.path))
        let photoFile = try XCTUnwrap(result.node(atPath: root.appendingPathComponent("Photo.PNG").path))

        XCTAssertEqual(result.search("photo").map { $0.name }, ["Photo.PNG", "PHOTO-RAW.dng", "photo-copy.png", "photo-small.png"])
        XCTAssertEqual(result.search("PHOTO", limit: 2).map { $0.name }, ["Photo.PNG", "PHOTO-RAW.dng"])
        XCTAssertEqual(result.search("photo", in: result.root).map { $0.id }, result.search("photo").map { $0.id })

        XCTAssertEqual(result.search("photo", in: albumNode).map { $0.name }, ["PHOTO-RAW.dng", "photo-small.png"])
        XCTAssertEqual(result.search("PHOTO", in: albumNode).map { $0.name }, ["PHOTO-RAW.dng", "photo-small.png"])
        XCTAssertEqual(result.search("photo", in: nestedNode).map { $0.name }, ["PHOTO-RAW.dng"])
        XCTAssertTrue(result.search("album", in: albumNode).isEmpty)
        XCTAssertEqual(result.search("album", in: result.root).map { $0.name }, ["album"])
        XCTAssertEqual(result.search("photo", in: albumNode, limit: 1).map { $0.name }, ["PHOTO-RAW.dng"])

        XCTAssertEqual(result.search("报告").map { $0.name }, ["报告-2026.pdf", "报告备份.pdf"])
        XCTAssertEqual(result.search("报告", in: chineseNode).map { $0.name }, ["报告备份.pdf"])
        XCTAssertTrue(result.search("报告", in: albumNode).isEmpty)
        XCTAssertEqual(Set(result.search("café").map { $0.name }), Set(["café.txt", "cafe.txt"]))
        XCTAssertTrue(result.search("café", in: albumNode).isEmpty)

        XCTAssertTrue(result.search("   ", in: albumNode).isEmpty)
        XCTAssertTrue(result.search("photo", in: albumNode, limit: 0).isEmpty)
        XCTAssertTrue(result.search("photo", in: photoFile).isEmpty)

        let other = try scanSync(root.path)
        XCTAssertTrue(other.search("photo", in: albumNode).isEmpty, "folder from another result is rejected")
        XCTAssertEqual(other.search("photo", in: other.root).count, 4)

        XCTAssertTrue(result.remove(albumNode))
        XCTAssertTrue(result.search("photo", in: albumNode).isEmpty)
        XCTAssertEqual(result.search("photo").map { $0.name }, ["Photo.PNG", "photo-copy.png"])
    }

    func testScanningMissingPathFailsGracefully() {
        let expectation = expectation(description: "start should fail")
        let task = DiskScanTask.start(rootPath: "/path/that/does/not/exist", displayName: "x", progress: { _ in }) { result in
            if case .failure(let error) = result, case ScanError.startFailed = error {
                expectation.fulfill()
            } else {
                XCTFail("expected startFailed, got \(result)")
            }
        }
        XCTAssertNil(task)
        wait(for: [expectation], timeout: 2)
    }

    func testScanOpenCodeVolumeOptional() throws {
        guard FileManager.default.fileExists(atPath: "/Volumes/OpenCode") else {
            throw XCTSkip("OpenCode volume not mounted")
        }
        let result = try scanSync("/Volumes/OpenCode", timeout: 120)
        XCTAssertGreaterThan(result.root.logicalSize, 0)
        XCTAssertGreaterThan(result.fileCount, 10)
    }

    // MARK: - Treemap & Sunburst on real trees

    func testTreemapLayoutForFixture() throws {
        let root = try makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try scanSync(root.path, options: ScanOptions(skipPaths: [root.appendingPathComponent("skipDir").path]))
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 640)
        let items = TreemapLayoutEngine.layout(node: result.root, in: bounds, maxDepth: 3)
        XCTAssertFalse(items.isEmpty)

        let top = items.filter { $0.depth == 0 }
        XCTAssertEqual(top.count, 3) // a.bin, sub, .hidden; empty.txt and the symlink have zero allocated size
        XCTAssertTrue(top.allSatisfy { $0.topIndex >= 0 })

        // Top-level cells don't overlap and stay inside.
        for i in 0..<top.count {
            XCTAssertTrue(bounds.insetBy(dx: -0.5, dy: -0.5).contains(top[i].rect))
            for j in (i + 1)..<top.count {
                XCTAssertFalse(top[i].rect.intersects(top[j].rect.insetBy(dx: 0.5, dy: 0.5)))
            }
        }

        let subCell = try XCTUnwrap(items.first { $0.name == "sub" && $0.depth == 0 })
        XCTAssertTrue(subCell.isDirectory)
        XCTAssertTrue(subCell.hasChildren)
        XCTAssertGreaterThan(subCell.headerHeight, 0)
        let subChildren = items.filter { $0.depth == 1 && $0.topIndex == subCell.topIndex }
        XCTAssertEqual(Set(subChildren.map { $0.name }), Set(["b.bin", "deep"]))
        for child in subChildren {
            XCTAssertTrue(subCell.rect.insetBy(dx: -0.1, dy: -0.1).contains(child.rect))
        }
        XCTAssertEqual(Set(items.map { $0.id }).count, items.count, "cell ids must be unique")
        for item in items where item.nodeID >= 0 {
            XCTAssertNotNil(result.node(id: item.nodeID), "unknown node id \(item.nodeID)")
        }
    }

    func testTreemapAggregatesManyChildren() {
        let root = FileNode(id: 0, name: "root", flags: FileNodeFlags.directory, errorCode: 0, depth: 0,
                            logicalSize: 0, allocatedSize: 0, fileCount: 0, ownLogicalSize: 0, ownAllocatedSize: 0,
                            parent: nil, rootURL: nil)
        var id = 1
        var total: UInt64 = 0
        for i in 1...50 {
            let node = FileNode(id: id, name: "file\(id)", flags: 0, errorCode: 0, depth: 1,
                                logicalSize: UInt64(i * 1000), allocatedSize: UInt64(i * 1000), fileCount: 1,
                                ownLogicalSize: UInt64(i * 1000), ownAllocatedSize: UInt64(i * 1000),
                                parent: root, rootURL: nil)
            root.children.append(node)
            total += UInt64(i * 1000)
            id += 1
        }
        root.allocatedSize = total
        root.logicalSize = total
        root.fileCount = 50
        let items = TreemapLayoutEngine.layout(node: root, in: CGRect(x: 0, y: 0, width: 800, height: 600))
        let top = items.filter { $0.depth == 0 }
        XCTAssertEqual(top.count, 28)
        let aggregate = try! XCTUnwrap(top.last { $0.isAggregate })
        XCTAssertTrue(aggregate.name.hasPrefix("其他 "))
        XCTAssertLessThan(aggregate.nodeID, 0)
        XCTAssertEqual(Set(top.map { $0.id }).count, top.count)
        XCTAssertEqual(top.reduce(UInt64(0)) { $0 + $1.size }, total)
    }

    func testSunburstLayout() throws {
        let root = try makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try scanSync(root.path, options: ScanOptions(skipPaths: [root.appendingPathComponent("skipDir").path]))
        let arcs = SunburstLayoutEngine.layout(root: result.root, maxDepth: 4)
        XCTAssertFalse(arcs.isEmpty)

        let top = arcs.filter { $0.depth == 0 }
        XCTAssertEqual(top.first?.name, "sub")
        for arc in arcs {
            XCTAssertGreaterThanOrEqual(arc.startAngle, 0)
            XCTAssertLessThanOrEqual(arc.endAngle, Double.pi * 2 + 0.0001)
            XCTAssertGreaterThan(arc.endAngle, arc.startAngle)
            XCTAssertLessThanOrEqual(arc.depth, 3)
        }
        // Ordered by angle and non-overlapping within each depth.
        for depth in 0..<4 {
            let ring = arcs.filter { $0.depth == depth }.sorted { $0.startAngle < $1.startAngle }
            for i in 1..<max(1, ring.count) {
                XCTAssertGreaterThanOrEqual(ring[i].startAngle, ring[i - 1].endAngle - 0.0001,
                                            "arcs overlap at depth \(depth)")
            }
        }
        // "sub" should have a child arc for "deep" and "b.bin".
        let sub = try XCTUnwrap(top.first { $0.name == "sub" })
        let nested = arcs.filter { $0.depth == 1 && $0.topIndex == sub.topIndex }
        XCTAssertEqual(Set(nested.map { $0.name }), Set(["b.bin", "deep"]))
        // Total top-level span (including gaps) stays below a full circle.
        let covered = top.reduce(0.0) { $0 + $1.span }
        XCTAssertLessThan(covered, Double.pi * 2)
        XCTAssertGreaterThan(covered, Double.pi * 2 * 0.9)
    }

    // MARK: - Optional manual benchmark

    func testBenchmarkHomeWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["DISKLENS_BENCH"] == "1" else {
            throw XCTSkip("Set DISKLENS_BENCH=1 to run the home directory benchmark")
        }
        let start = Date()
        let result = try scanSync(NSHomeDirectory(), options: ScanOptions(skipPaths: []), timeout: 300)
        let elapsed = Date().timeIntervalSince(start)
        print(String(format: "BENCH home: %.3fs wall, %.3fs engine, %d files, %d entries, %@, skipped %d",
                     elapsed, result.scanDuration, result.fileCount, result.scannedEntries,
                     ByteFormat.string(result.totalAllocated), result.skippedCount))
        XCTAssertGreaterThan(result.fileCount, 1000)
    }
}
