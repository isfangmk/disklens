import XCTest
import Foundation
import Darwin
@testable import DiskLensKit

private let cleanupFixedNow = Date(timeIntervalSince1970: 1_800_000_000)

private func setFileModificationTime(_ path: String, to date: Date) {
    let seconds = Int(date.timeIntervalSince1970)
    let times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
    times.withUnsafeBufferPointer { buffer in
        _ = utimes(path, buffer.baseAddress)
    }
}

/// Builds a synthetic scan result in memory so path and time boundaries can be
/// tested without touching the filesystem.
private final class SyntheticTreeBuilder {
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
                         size: UInt64,
                         modifiedAt: Date?) -> FileNode {
        let node = FileNode(id: nextID, name: name,
                            flags: isDirectory ? FileNodeFlags.directory : 0,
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
    func addDirectory(_ path: String) -> FileNode {
        let parts = path.split(separator: "/").map(String.init)
        var parent = root
        for part in parts {
            if let existing = existingChild(named: part, of: parent) {
                parent = existing
            } else {
                parent = addNode(name: part, to: parent, isDirectory: true, size: 0, modifiedAt: nil)
            }
        }
        return parent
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
                parent = addNode(name: dir, to: parent, isDirectory: true, size: 0, modifiedAt: nil)
            }
        }
        return addNode(name: parts.last!, to: parent, isDirectory: false, size: size, modifiedAt: modifiedAt)
    }

    func result(displayName: String = "home") -> ScanResult {
        ScanResult(root: root, rootURL: rootURL, displayName: displayName, nodes: nodes,
                   createdAt: Date(), scanDuration: 0, skippedCount: 0,
                   scannedEntries: nodes.count, directoryCount: 1, volumePath: nil)
    }
}

final class CleanupAdvisorTests: XCTestCase {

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

    private func makeCleanupHome(now: Date) throws -> URL {
        let home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("disklens-cleanup-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default
        func write(_ relative: String, bytes: Int) throws -> URL {
            let url = home.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: bytes).write(to: url)
            return url
        }
        _ = try write("Library/Developer/Xcode/DerivedData/App-abc/Build/main.o", bytes: 120_000)
        _ = try write("Library/Developer/Xcode/iOS DeviceSupport/17.0/Symbols/UIKit", bytes: 50_000)
        _ = try write("Library/Developer/Xcode/watchOS DeviceSupport/10.0/Symbols/WatchKit", bytes: 30_000)
        _ = try write("Library/Developer/Xcode/Archives/2026/App.xcarchive/Info.plist", bytes: 900_000)
        _ = try write(".npm/_cacache/content-v2/index", bytes: 40_000)
        _ = try write("Library/Caches/Homebrew/downloads/bottle.tar.gz", bytes: 60_000)
        _ = try write("Library/Caches/pip/http/cache.bin", bytes: 20_000)
        _ = try write("Library/Caches/CocoaPods/Pods/spec.json", bytes: 10_000)
        _ = try write("Library/Caches/com.example.app/cache.db", bytes: 15_000)
        _ = try write("Library/Logs/DiagnosticReports/crash.ips", bytes: 12_000)
        _ = try write("Library/Application Support/Keep/important.db", bytes: 500_000)
        _ = try write("Library/Application Support/MobileSync/Backup/device/file", bytes: 500_000)
        let oldBig = try write("Downloads/old-big.dmg", bytes: 101_000_000)
        let recentBig = try write("Downloads/recent-big.dmg", bytes: 20_000)
        let oldSmall = try write("Downloads/old-small.zip", bytes: 200)
        let oldNested = try write("Downloads/nested/old-nested.iso", bytes: 8_000)
        _ = try write(".Trash/deleted.txt", bytes: 5_000)
        setFileModificationTime(oldBig.path, to: now.addingTimeInterval(-200 * 86_400))
        setFileModificationTime(recentBig.path, to: now.addingTimeInterval(-86_400))
        setFileModificationTime(oldSmall.path, to: now.addingTimeInterval(-200 * 86_400))
        setFileModificationTime(oldNested.path, to: now.addingTimeInterval(-200 * 86_400))
        return home
    }

    // MARK: - Rules

    func testRulesRisksAndTotals() {
        let now = cleanupFixedNow
        let home = "/Users/tester"
        let builder = SyntheticTreeBuilder(path: home)
        builder.addFile("Library/Developer/Xcode/DerivedData/App-abc/Build/main.o", size: 1_000)
        builder.addFile("Library/Developer/Xcode/iOS DeviceSupport/17.0/Symbols/UIKit", size: 200)
        builder.addFile("Library/Developer/Xcode/watchOS DeviceSupport/10.0/Symbols/WatchKit", size: 300)
        builder.addFile("Library/Developer/Xcode/macOS DeviceSupport/14.0/Symbols/AppKit", size: 999)
        builder.addFile(".npm/_cacache/content-v2/index", size: 400)
        builder.addFile("Library/Caches/Homebrew/downloads/bottle.tar.gz", size: 500)
        builder.addFile("Library/Caches/pip/http/cache.bin", size: 50)
        builder.addFile("Library/Caches/CocoaPods/Pods/spec.json", size: 600)
        builder.addFile("Library/Caches/com.example.app/cache.db", size: 700)
        builder.addFile("Library/Logs/DiagnosticReports/crash.ips", size: 300)
        builder.addFile("Library/Developer/Xcode/Archives/2026/App.xcarchive/Info.plist", size: 9_000)
        builder.addFile("Library/Application Support/MobileSync/Backup/device/file", size: 9_000)
        builder.addFile("Library/Application Support/Keep/important.db", size: 9_000)

        let oldTime = now.addingTimeInterval(-200 * 86_400)
        builder.addFile("Downloads/big-130.bin", size: 130_000_000, modifiedAt: oldTime)
        builder.addFile("Downloads/big-120.bin", size: 120_000_000, modifiedAt: oldTime)
        builder.addFile("Downloads/big-100m-plus.bin", size: 100_000_001, modifiedAt: oldTime)
        builder.addFile("Downloads/big-exact-100m.bin", size: 100_000_000, modifiedAt: oldTime)
        builder.addFile("Downloads/big-exact-age.bin", size: 140_000_000,
                        modifiedAt: now.addingTimeInterval(-180 * 86_400))
        builder.addFile("Downloads/big-just-over-age.bin", size: 110_000_000,
                        modifiedAt: now.addingTimeInterval(-(180 * 86_400 + 1)))
        builder.addFile("Downloads/big-no-mtime.bin", size: 150_000_000, modifiedAt: nil)
        builder.addFile("Downloads/big-recent.bin", size: 160_000_000,
                        modifiedAt: now.addingTimeInterval(-10 * 86_400))
        builder.addFile("Downloads/small-old.bin", size: 5_000, modifiedAt: oldTime)
        builder.addFile("Downloads/nested/old-nested.bin", size: 105_000_000, modifiedAt: oldTime)
        builder.addFile(".Trash/deleted.txt", size: 500)

        let result = builder.result()
        let advisor = CleanupAdvisor(homeDirectory: URL(fileURLWithPath: home, isDirectory: true))
        let suggestions = advisor.suggestions(for: result, now: now)

        XCTAssertEqual(suggestions.map { $0.id },
                       ["xcode-derived-data", "xcode-device-support", "dev-tool-caches", "app-caches",
                        "logs", "old-downloads", "trash"])
        XCTAssertEqual(suggestions.map { $0.risk },
                       [.safe, .safe, .safe, .review, .review, .review, .viewOnly])
        XCTAssertEqual(suggestions.map { $0.action },
                       [.moveToTrash, .moveToTrash, .moveToTrash, .moveToTrash,
                        .moveToTrash, .moveToTrash, .openTrash])
        XCTAssertEqual(suggestions.map { $0.title },
                       ["Xcode DerivedData", "Xcode DeviceSupport", "开发工具缓存", "应用缓存",
                        "日志", "旧下载", "废纸篓"])
        XCTAssertTrue(suggestions.allSatisfy { !$0.reason.isEmpty })
        XCTAssertEqual(suggestions.reduce(UInt64(0)) { $0 + $1.totalSize }, 565_005_701)
        for suggestion in suggestions {
            XCTAssertEqual(suggestion.totalSize,
                           suggestion.matches.reduce(UInt64(0)) { $0 + $1.size },
                           "total for \(suggestion.id)")
            XCTAssertFalse(suggestion.matches.isEmpty)
            XCTAssertTrue(suggestion.matches.allSatisfy { match in
                result.node(id: match.nodeID) === match.node && match.size > 0
            }, "live positive matches for \(suggestion.id)")
        }

        XCTAssertEqual(suggestions[0].matches.map { $0.path }, [home + "/Library/Developer/Xcode/DerivedData"])
        XCTAssertEqual(suggestions[0].totalSize, 1_000)
        XCTAssertEqual(suggestions[1].matches.map { $0.name }, ["iOS DeviceSupport", "watchOS DeviceSupport"])
        XCTAssertEqual(suggestions[1].matches.map { $0.path },
                       [home + "/Library/Developer/Xcode/iOS DeviceSupport",
                        home + "/Library/Developer/Xcode/watchOS DeviceSupport"])
        XCTAssertEqual(suggestions[1].totalSize, 500)
        XCTAssertFalse(suggestions.flatMap { $0.matches }
            .contains { $0.path.contains("/macOS DeviceSupport") })
        XCTAssertEqual(suggestions[2].matches.map { $0.path },
                       [home + "/.npm/_cacache", home + "/Library/Caches/Homebrew",
                        home + "/Library/Caches/pip", home + "/Library/Caches/CocoaPods"])
        XCTAssertEqual(suggestions[2].totalSize, 1_550)
        XCTAssertEqual(suggestions[3].matches.map { $0.path }, [home + "/Library/Caches"])
        XCTAssertEqual(suggestions[3].totalSize, 1_850)
        XCTAssertEqual(suggestions[4].matches.map { $0.path }, [home + "/Library/Logs"])
        XCTAssertEqual(suggestions[4].totalSize, 300)
        XCTAssertEqual(suggestions[5].matches.map { $0.name },
                       ["big-130.bin", "big-120.bin", "big-just-over-age.bin", "old-nested.bin", "big-100m-plus.bin"])
        XCTAssertEqual(suggestions[5].matches.map { $0.size },
                       [130_000_000, 120_000_000, 110_000_000, 105_000_000, 100_000_001])
        XCTAssertEqual(suggestions[5].totalSize, 565_000_001)
        let justOver = suggestions[5].matches.first { $0.name == "big-just-over-age.bin" }
        XCTAssertNotNil(justOver?.modifiedAt)
        if let modified = justOver?.modifiedAt {
            XCTAssertEqual(modified.timeIntervalSince1970,
                           now.addingTimeInterval(-(180 * 86_400 + 1)).timeIntervalSince1970,
                           accuracy: 1.0)
        }
        XCTAssertEqual(suggestions[6].matches.map { $0.path }, [home + "/.Trash"])
        XCTAssertEqual(suggestions[6].totalSize, 500)

        let allMatches = suggestions.flatMap { $0.matches }
        XCTAssertFalse(allMatches.contains { match in
            let path = match.path
            return path.contains("/Archives/") || path.contains("/Application Support/") || path.contains("/MobileSync/")
        })

        let repeated = advisor.suggestions(for: result, now: now)
        XCTAssertEqual(repeated.map { $0.id }, suggestions.map { $0.id })
        XCTAssertEqual(repeated.flatMap { $0.nodeIDs }, suggestions.flatMap { $0.nodeIDs })
    }

    func testOldDownloadLimitKeepsTwentyLargest() {
        let oldTime = cleanupFixedNow.addingTimeInterval(-200 * 86_400)
        let builder = SyntheticTreeBuilder(path: "/Users/limited")
        for i in 0..<25 {
            builder.addFile("Downloads/file\(String(format: "%02d", i)).bin",
                            size: UInt64(101 + i) * 1_000_000,
                            modifiedAt: oldTime)
        }
        builder.addFile("Downloads/too-small.bin", size: 100_000_000, modifiedAt: oldTime)
        builder.addFile("Downloads/no-time.bin", size: 999_000_000, modifiedAt: nil)
        builder.addFile("Downloads/recent.bin", size: 999_000_000,
                        modifiedAt: cleanupFixedNow.addingTimeInterval(-10 * 86_400))
        let suggestions = CleanupAdvisor(homeDirectory: builder.rootURL)
            .suggestions(for: builder.result(), now: cleanupFixedNow)
        XCTAssertEqual(suggestions.map { $0.id }, ["old-downloads"])
        let old = suggestions[0]
        XCTAssertEqual(old.matches.count, 20)
        XCTAssertEqual(old.matches.map { $0.name },
                       (5..<25).reversed().map { String(format: "file%02d.bin", $0) })
        XCTAssertEqual(old.matches.first?.size, 125_000_000)
        XCTAssertEqual(old.matches.last?.size, 106_000_000)
        XCTAssertEqual(old.totalSize, old.matches.reduce(UInt64(0)) { $0 + $1.size })
    }

    func testRemovalRecomputesSuggestions() {
        let now = cleanupFixedNow
        let oldTime = now.addingTimeInterval(-200 * 86_400)
        let builder = SyntheticTreeBuilder(path: "/Users/mutable")
        builder.addFile("Library/Developer/Xcode/DerivedData/App/Build/main.o", size: 1_000)
        builder.addFile("Library/Developer/Xcode/iOS DeviceSupport/17.0/UIKit", size: 200)
        builder.addFile("Library/Developer/Xcode/watchOS DeviceSupport/10.0/WatchKit", size: 300)
        builder.addFile("Downloads/old.bin", size: 101_000_000, modifiedAt: oldTime)
        builder.addFile(".Trash/deleted.txt", size: 500)
        let result = builder.result()
        let advisor = CleanupAdvisor(homeDirectory: builder.rootURL)

        let initial = advisor.suggestions(for: result, now: now)
        XCTAssertEqual(initial.map { $0.id }, ["xcode-derived-data", "xcode-device-support", "old-downloads", "trash"])
        let initialTotal = initial.reduce(UInt64(0)) { $0 + $1.totalSize }
        XCTAssertEqual(initialTotal, 101_002_000)

        let derivedPath = builder.rootURL.appendingPathComponent("Library/Developer/Xcode/DerivedData").path
        XCTAssertTrue(result.remove(try! XCTUnwrap(result.node(atPath: derivedPath))))
        let afterDerived = advisor.suggestions(for: result, now: now)
        XCTAssertEqual(afterDerived.map { $0.id }, ["xcode-device-support", "old-downloads", "trash"])
        XCTAssertEqual(afterDerived.reduce(UInt64(0)) { $0 + $1.totalSize }, initialTotal - 1_000)

        let iosPath = builder.rootURL.appendingPathComponent("Library/Developer/Xcode/iOS DeviceSupport").path
        XCTAssertTrue(result.remove(try! XCTUnwrap(result.node(atPath: iosPath))))
        let device = advisor.suggestions(for: result, now: now).first { $0.id == "xcode-device-support" }
        XCTAssertEqual(device?.matches.map { $0.name }, ["watchOS DeviceSupport"])
        XCTAssertEqual(device?.totalSize, 300)

        let watchPath = builder.rootURL.appendingPathComponent("Library/Developer/Xcode/watchOS DeviceSupport").path
        XCTAssertTrue(result.remove(try! XCTUnwrap(result.node(atPath: watchPath))))
        XCTAssertFalse(advisor.suggestions(for: result, now: now).contains { $0.id == "xcode-device-support" })

        let downloadPath = builder.rootURL.appendingPathComponent("Downloads/old.bin").path
        XCTAssertTrue(result.remove(try! XCTUnwrap(result.node(atPath: downloadPath))))
        XCTAssertFalse(advisor.suggestions(for: result, now: now).contains { $0.id == "old-downloads" })

        let trashPath = builder.rootURL.appendingPathComponent(".Trash").path
        XCTAssertTrue(result.remove(try! XCTUnwrap(result.node(atPath: trashPath))))
        XCTAssertTrue(advisor.suggestions(for: result, now: now).isEmpty)
    }

    func testScansWithoutHomeLocationsHaveNoSuggestions() {
        let now = cleanupFixedNow
        let advisor = CleanupAdvisor(homeDirectory: URL(fileURLWithPath: "/Users/tester", isDirectory: true))

        let apps = SyntheticTreeBuilder(path: "/Applications")
        apps.addFile("Safari.app/Contents/MacOS/Safari", size: 5_000)
        apps.addFile("Utilities/Tool", size: 100)
        XCTAssertTrue(advisor.suggestions(for: apps.result(), now: now).isEmpty)

        let minimal = SyntheticTreeBuilder(path: "/Users/minimal")
        minimal.addFile("Library/Developer/Xcode/DerivedData/Empty/empty.o", size: 0)
        minimal.addFile("Library/Caches/EmptyCache/zero", size: 0)
        XCTAssertTrue(CleanupAdvisor(homeDirectory: minimal.rootURL)
            .suggestions(for: minimal.result(), now: now).isEmpty)
    }

    func testFixtureHomeScanMatchesAllRules() throws {
        let now = Date()
        let home = try makeCleanupHome(now: now)
        defer { try? FileManager.default.removeItem(at: home) }
        let result = try scanSync(home.path)
        let suggestions = CleanupAdvisor(homeDirectory: home).suggestions(for: result, now: now)

        XCTAssertEqual(suggestions.map { $0.id },
                       ["xcode-derived-data", "xcode-device-support", "dev-tool-caches", "app-caches",
                        "logs", "old-downloads", "trash"])
        let allMatches = suggestions.flatMap { $0.matches }
        XCTAssertEqual(suggestions.reduce(UInt64(0)) { $0 + $1.totalSize },
                       allMatches.reduce(UInt64(0)) { $0 + $1.size })

        let derived = try XCTUnwrap(suggestions.first { $0.id == "xcode-derived-data" })
        XCTAssertTrue(derived.matches.first?.path.hasSuffix("/Library/Developer/Xcode/DerivedData") == true)
        XCTAssertGreaterThan(derived.totalSize, 0)

        let device = try XCTUnwrap(suggestions.first { $0.id == "xcode-device-support" })
        XCTAssertEqual(device.matches.map { $0.name }, ["iOS DeviceSupport", "watchOS DeviceSupport"])

        let dev = try XCTUnwrap(suggestions.first { $0.id == "dev-tool-caches" })
        XCTAssertEqual(dev.matches.map { $0.name }, ["_cacache", "Homebrew", "pip", "CocoaPods"])

        let old = try XCTUnwrap(suggestions.first { $0.id == "old-downloads" })
        XCTAssertEqual(old.matches.map { $0.name }, ["old-big.dmg"])
        let modified = try XCTUnwrap(old.matches.first?.modifiedAt)
        XCTAssertLessThan(modified, now.addingTimeInterval(-180 * 86_400))

        let trash = try XCTUnwrap(suggestions.first { $0.id == "trash" })
        XCTAssertEqual(trash.action, .openTrash)
        XCTAssertEqual(trash.risk, .viewOnly)

        XCTAssertFalse(allMatches.contains { match in
            let path = match.path
            return path.contains("/Archives/") || path.contains("/Application Support/") || path.contains("/MobileSync/")
        })
    }
}
