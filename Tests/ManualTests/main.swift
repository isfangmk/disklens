import Foundation
import CoreGraphics
import Darwin
import DiskLensKit

let fixtureModificationDate = Date(timeIntervalSince1970: 1_700_000_000)

func setModificationTime(_ path: String, to date: Date) {
    let seconds = Int(date.timeIntervalSince1970)
    let times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
    times.withUnsafeBufferPointer { buffer in
        _ = utimes(path, buffer.baseAddress)
    }
}

func calendarDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}

/// Builds a synthetic scan result in memory for testing library rules without
/// touching the filesystem.
final class SyntheticTreeBuilder {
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
                parent = addNode(name: dir, to: parent, isDirectory: true, size: 0, modifiedAt: nil)
            }
        }
        if let existing = existingChild(named: parts.last!, of: parent) {
            return existing
        }
        let node = FileNode(id: nextID, name: parts.last!,
                            flags: FileNodeFlags.directory | FileNodeFlags.package,
                            errorCode: 0, depth: parent.depth + 1,
                            logicalSize: 0, allocatedSize: 0, fileCount: 0,
                            ownLogicalSize: 0, ownAllocatedSize: 0,
                            parent: parent, rootURL: nil, modifiedAt: modifiedAt)
        nextID += 1
        nodes.append(node)
        parent.attach(node)
        return node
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

func makeCleanupHome(now: Date) throws -> URL {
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
    setModificationTime(oldBig.path, to: now.addingTimeInterval(-200 * 86_400))
    setModificationTime(recentBig.path, to: now.addingTimeInterval(-86_400))
    setModificationTime(oldSmall.path, to: now.addingTimeInterval(-200 * 86_400))
    setModificationTime(oldNested.path, to: now.addingTimeInterval(-200 * 86_400))
    return home
}

// Standalone test harness used by scripts/test_kit.sh. It exercises the same
// behaviours as the XCTest suite and works with a Command Line Tools-only
// installation (where XCTest / SwiftPM are unavailable).

var failures = 0
var checks = 0

func check(_ condition: Bool, _ message: String, line: UInt = #line) {
    checks += 1
    if !condition {
        failures += 1
        print("  ✗ line \(line): \(message)")
    }
}

func checkEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ message: String = "", line: UInt = #line) {
    checks += 1
    if lhs != rhs {
        failures += 1
        print("  ✗ line \(line): \(message) — got \(lhs), expected \(rhs)")
    }
}

func checkClose(_ lhs: Double, _ rhs: Double, accuracy: Double, _ message: String = "", line: UInt = #line) {
    checks += 1
    if abs(lhs - rhs) > accuracy {
        failures += 1
        print("  ✗ line \(line): \(message) — got \(lhs), expected \(rhs) ± \(accuracy)")
    }
}

func section(_ name: String) { print("• \(name)") }

func pump(until condition: () -> Bool, timeout: TimeInterval = 30) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    return condition()
}

func scanSync(_ path: String, options: ScanOptions = ScanOptions(), displayName: String? = nil, timeout: TimeInterval = 60) -> ScanResult? {
    var finished = false
    var output: Result<ScanResult, ScanError>?
    let task = DiskScanTask.start(rootPath: path,
                                  displayName: displayName ?? URL(fileURLWithPath: path).lastPathComponent,
                                  options: options,
                                  progress: { _ in }) { result in
        output = result
        finished = true
    }
    if task == nil {
        // Immediate start failures still deliver their completion asynchronously.
        _ = pump(until: { finished }, timeout: 2)
        if case .failure(let error) = output {
            print("  start failed as expected: \(error.localizedDescription)")
        }
        return nil
    }
    _ = pump(until: { finished }, timeout: timeout)
    check(finished, "scan timed out for \(path)")
    if case .success(let result)? = output { return result }
    return nil
}

func makeFixture() throws -> URL {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("disklens-tests-\(UUID().uuidString)", isDirectory: true)
    let fm = FileManager.default
    try fm.createDirectory(at: root.appendingPathComponent("sub/deep"), withIntermediateDirectories: true)
    try fm.createDirectory(at: root.appendingPathComponent("skipDir"), withIntermediateDirectories: true)

    func write(_ relative: String, bytes: Int, fill: UInt8 = 0x5A) throws {
        let url = root.appendingPathComponent(relative)
        var data = Data(count: bytes)
        if bytes > 0 {
            data.withUnsafeMutableBytes { buffer in
                if let base = buffer.baseAddress { memset(base, Int32(fill), bytes) }
            }
        }
        try data.write(to: url)
    }

    try write("a.bin", bytes: 10_000, fill: 1)
    try write("sub/b.bin", bytes: 25_000, fill: 2)
    try write("sub/deep/c.bin", bytes: 5_000, fill: 3)
    try write("empty.txt", bytes: 0)
    try write(".hidden", bytes: 123, fill: 4)
    try write("skipDir/ignored.bin", bytes: 40_000, fill: 5)
    try fm.createSymbolicLink(atPath: root.appendingPathComponent("link").path, withDestinationPath: "a.bin")
    setModificationTime(root.appendingPathComponent("a.bin").path, to: fixtureModificationDate)
    setModificationTime(root.appendingPathComponent("sub").path, to: fixtureModificationDate.addingTimeInterval(-3_600))
    setModificationTime(root.path, to: fixtureModificationDate)
    return root
}

/// Creates a tree with enough entries that a scan cannot finish before the
/// test gets a chance to cancel it, even on a fast machine.
func makeBusyFixture(directories: Int = 120, filesPerDirectory: Int = 60) throws -> URL {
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

section("Formatting")
checkEqual(ByteFormat.string(0), "0 B")
checkEqual(ByteFormat.string(999), "999 B")
checkEqual(ByteFormat.string(1_000), "1 KB")
checkEqual(ByteFormat.string(1_500), "1.5 KB")
checkEqual(ByteFormat.string(12_340_000), "12.3 MB")
checkEqual(ByteFormat.string(348_380_860), "348 MB")
checkEqual(ByteFormat.string(1_234_567_890), "1.23 GB")
checkEqual(ByteFormat.string(21_300_000_000), "21.3 GB")
checkEqual(ByteFormat.string(245_107_195_904), "245 GB")
checkEqual(ByteFormat.parts(21_300_000_000).unit, "GB")
checkEqual(CountFormat.string(233639), "233,639")
checkEqual(CountFormat.string(1_234_567), "1,234,567")
checkEqual(CountFormat.string(0), "0")
checkEqual(CountFormat.string(-1_234), "-1,234")
checkEqual(SignedByteFormat.string(0), "0 B")
checkEqual(SignedByteFormat.string(1_500), "+1.5 KB")
checkEqual(SignedByteFormat.string(-1_500), "-1.5 KB")
check(SignedByteFormat.string(Int64.min).hasPrefix("-"), "signed byte formatting handles Int64.min")
checkEqual(SignedCountFormat.string(0), "0")
checkEqual(SignedCountFormat.string(1_234), "+1,234")
checkEqual(SignedCountFormat.string(-1_234), "-1,234")
check(SignedCountFormat.string(Int.min).hasPrefix("-"), "signed count formatting handles Int.min")
checkEqual(PercentageFormat.string(0.126), "13%")
checkEqual(PercentageFormat.string(0.004), "0.40%")
checkEqual(DurationFormat.string(0.42), "0.42 秒")
checkEqual(DurationFormat.string(1.84), "1.8 秒")
checkEqual(DurationFormat.string(72), "1 分 12 秒")
let formatNow = calendarDate(2026, 12, 19)
checkEqual(DateFormat.shortDate(calendarDate(2026, 3, 5), now: formatNow), "3月5日", "same year date")
checkEqual(DateFormat.shortDate(calendarDate(2025, 12, 31), now: formatNow), "2025-12-31", "other year date")
checkEqual(DateFormat.shortDate(calendarDate(2026, 12, 19), now: formatNow), "12月19日", "same day date")
checkEqual(DateFormat.timestamp(formatNow, now: formatNow), "今天 12:00", "timestamp same day")
let formatEarlierSameDay = formatNow.addingTimeInterval(-3_600)
checkEqual(DateFormat.timestamp(formatEarlierSameDay, now: formatNow), "今天 11:00", "timestamp earlier same day")
var formatCalendar = Calendar(identifier: .gregorian)
formatCalendar.timeZone = .current
let formatYesterday = formatCalendar.date(byAdding: .day, value: -1, to: formatNow)!
checkEqual(DateFormat.timestamp(formatYesterday, now: formatNow), "昨天 12:00", "timestamp yesterday")
checkEqual(DateFormat.timestamp(calendarDate(2026, 3, 5), now: formatNow), "3月5日 12:00", "timestamp same year date")
checkEqual(DateFormat.timestamp(calendarDate(2025, 12, 31), now: formatNow), "2025年12月31日 12:00", "timestamp other year date")

// MARK: - Squarify

section("Squarified treemap")
do {
    let bounds = CGRect(x: 0, y: 0, width: 800, height: 500)
    let values: [Double] = [6, 6, 4, 3, 2, 2, 1, 0, 0.5]
    let rects = TreemapLayoutEngine.squarify(values: values, in: bounds)
    checkEqual(rects.count, values.count)
    check(rects[7] == .zero, "zero value gets zero rect")
    let total = values.reduce(0, +)
    let boundsArea = Double(bounds.width * bounds.height)
    var areaSum = 0.0
    for (index, rect) in rects.enumerated() where values[index] > 0 {
        check(bounds.insetBy(dx: -0.01, dy: -0.01).contains(rect), "rect \(index) inside bounds")
        check(rect.width > 0 && rect.height > 0, "rect \(index) positive size")
        checkClose(Double(rect.width * rect.height), boundsArea * values[index] / total, accuracy: 0.6, "area \(index)")
        areaSum += Double(rect.width * rect.height)
    }
    checkClose(areaSum, boundsArea, accuracy: 0.6, "area sum")
    for i in 0..<rects.count where values[i] > 0 {
        for j in (i + 1)..<rects.count where values[j] > 0 {
            let overlap = rects[i].intersection(rects[j])
            check(overlap.isNull || overlap.width < 0.01 || overlap.height < 0.01, "no overlap \(i)-\(j): \(overlap)")
        }
    }
    let equal = TreemapLayoutEngine.squarify(values: [1, 1, 1, 1], in: CGRect(x: 0, y: 0, width: 100, height: 100))
    for rect in equal { checkClose(Double(rect.width * rect.height), 2500, accuracy: 1.0, "equal weight area") }
    let extreme = TreemapLayoutEngine.squarify(values: [100, 1, 1, 1], in: CGRect(x: 10, y: 20, width: 400, height: 300))
    checkClose(Double(extreme[0].width * extreme[0].height), 400 * 300 * 100 / 103, accuracy: 600, "extreme weight area")
}

// MARK: - Scanner on fixture

section("Scanner (fixture)")
do {
    let root = try makeFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let skip = root.appendingPathComponent("skipDir").path
    guard let result = scanSync(root.path, options: ScanOptions(skipPaths: [skip])) else {
        print("  ✗ fixture scan returned no result")
        exit(1)
    }
    checkEqual(result.root.name, root.lastPathComponent)
    let names = Set(result.root.children.map { $0.name })
    checkEqual(names, Set(["a.bin", "sub", "empty.txt", ".hidden", "link"]))
    check(!names.contains("skipDir"), "skip path is excluded")

    guard let a = result.root.children.first(where: { $0.name == "a.bin" }),
          let sub = result.root.children.first(where: { $0.name == "sub" }),
          let hidden = result.root.children.first(where: { $0.name == ".hidden" }),
          let link = result.root.children.first(where: { $0.name == "link" }),
          let empty = result.root.children.first(where: { $0.name == "empty.txt" }),
          let deep = sub.children.first(where: { $0.name == "deep" }) else {
        print("  ✗ missing expected nodes")
        exit(1)
    }
    checkEqual(a.logicalSize, 10_000)
    check(a.allocatedSize >= 10_000, "allocated >= logical")
    checkEqual(hidden.logicalSize, 123)
    checkEqual(empty.logicalSize, 0)
    check(hidden.isHidden, ".hidden flag")
    check(link.isSymlink && !link.isDirectory, "symlink flag and not followed")
    checkEqual(sub.logicalSize, 30_000)
    checkEqual(deep.logicalSize, 5_000)
    checkEqual(sub.children.count, 2)
    check(!sub.hasReadError, "no read error")
    var leafSum: UInt64 = 0
    for case let node? in result.nodes where !node.isDirectory { leafSum += node.logicalSize }
    checkEqual(result.root.logicalSize, leafSum)
    checkEqual(result.root.logicalSize, UInt64(40_128))
    checkEqual(result.directoryCount, 3)
    checkEqual(result.root.fileCount, 6)
    checkEqual(result.skippedCount, 0)
    check(a.modifiedAt != nil, "file carries modifiedAt")
    if let modified = a.modifiedAt {
        checkClose(modified.timeIntervalSince1970, fixtureModificationDate.timeIntervalSince1970,
                   accuracy: 1.0, "file modifiedAt matches utimes")
    }
    check(sub.modifiedAt != nil, "directory carries modifiedAt")
    if let modified = sub.modifiedAt {
        checkClose(modified.timeIntervalSince1970,
                   fixtureModificationDate.addingTimeInterval(-3_600).timeIntervalSince1970,
                   accuracy: 1.0, "directory modifiedAt matches utimes")
    }
    check(result.root.modifiedAt != nil, "root carries modifiedAt")
    if let modified = result.root.modifiedAt {
        checkClose(modified.timeIntervalSince1970, fixtureModificationDate.timeIntervalSince1970,
                   accuracy: 1.0, "root modifiedAt matches utimes")
    }
    check(link.modifiedAt != nil, "symlink carries modifiedAt")
    let unavailableTime = FileNode(id: 4242, name: "no-time", flags: 0, errorCode: 0, depth: 1,
                                   logicalSize: 0, allocatedSize: 0, fileCount: 1,
                                   ownLogicalSize: 0, ownAllocatedSize: 0, parent: nil, rootURL: nil)
    check(unavailableTime.modifiedAt == nil, "missing modified time defaults to nil")
    checkEqual(a.url.standardizedFileURL.path, root.appendingPathComponent("a.bin").path)
    checkEqual(deep.url.standardizedFileURL.path, root.appendingPathComponent("sub/deep").path)
    checkEqual(deep.relativePath, "sub/deep")
    check(result.node(atPath: root.appendingPathComponent("sub/deep").path) === deep, "node(atPath:) finds deep")
    check(result.node(atPath: "/definitely/outside") == nil, "node(atPath:) rejects outside")
    checkEqual(result.largestFiles(limit: 2).map { $0.name }, ["b.bin", "a.bin"])
    checkEqual(result.search("bin").first?.name, "b.bin")
    check(result.search("   ").isEmpty, "empty query")
    checkEqual(result.search("hidden").first?.name, ".hidden")
    for case let node? in result.nodes {
        check(result.node(id: node.id) === node, "lookup table id \(node.id)")
    }

    // Largest files can be scoped to any folder; the scan root is the global list.
    checkEqual(result.largestFiles(in: sub).map { $0.name }, ["b.bin", "c.bin"], "largest files inside sub")
    checkEqual(result.largestFiles(in: sub, limit: 1).map { $0.name }, ["b.bin"], "limit applies inside folder")
    checkEqual(result.largestFiles(in: deep).map { $0.name }, ["c.bin"], "largest files inside deep")
    check(result.largestFiles(in: a).isEmpty, "file as scope yields no files")
    check(result.largestFiles(in: sub, limit: 0).isEmpty, "zero limit yields no files")
    checkEqual(result.largestFiles(in: result.root).map { $0.name }, result.largestFiles().map { $0.name }, "root scope equals global list")
    check(!result.largestFiles(includeHidden: false).contains { $0.name == ".hidden" }, "hidden files can be excluded")
    check(result.largestFiles(in: sub).allSatisfy { !$0.isDirectory && $0.size > 0 && $0.parent === sub || $0.parent?.parent === sub }, "scoped files come from the subtree")

    // Removal updates ancestors and queries.
    let beforeAllocated = result.root.allocatedSize
    let beforeFiles = result.root.fileCount
    let beforeDirs = result.directoryCount
    let subAllocated = sub.allocatedSize
    check(!result.remove(result.root), "root can't be removed")
    check(result.remove(sub), "remove sub")
    checkEqual(result.root.allocatedSize, beforeAllocated - subAllocated)
    checkEqual(result.root.fileCount, beforeFiles - 2)
    checkEqual(result.directoryCount, beforeDirs - 2)
    check(sub.isRemoved && deep.isRemoved, "subtree marked removed")
    check(result.node(id: sub.id) == nil, "removed node nil")
    check(result.node(id: deep.id) == nil, "removed child nil")
    check(!result.root.children.contains { $0.name == "sub" }, "detached from parent")
    check(!result.search("b.bin").contains { $0 === sub }, "search skips removed")
    check(!result.largestFiles(limit: 10).contains { $0 === deep }, "largestFiles skips removed")
    check(!result.remove(sub), "can't remove twice")
    check(result.largestFiles(in: sub).isEmpty, "removed subtree has no largest files")
    check(!result.largestFiles().contains { $0.name == "b.bin" || $0.name == "c.bin" }, "removed files leave the scoped root list")

    // Layouts on the scan result (fresh result, same skip option).
    guard let fresh = scanSync(root.path, options: ScanOptions(skipPaths: [skip])) else { exit(1) }

    // Nodes are bound to the result they came from. Ids restart at zero for
    // every scan, so removing a node of `fresh` through the older `result`
    // must be rejected instead of touching an unrelated live node.
    if let freshSub = fresh.root.children.first(where: { $0.name == "sub" }) {
        let resultAllocated = result.root.allocatedSize
        let resultDirs = result.directoryCount
        let freshAllocated = fresh.root.allocatedSize
        let freshDirs = fresh.directoryCount
        let freshRootIDNode = fresh.node(id: sub.id)
        check(!result.remove(freshSub), "foreign node is rejected by remove")
        checkEqual(result.root.allocatedSize, resultAllocated, "old result untouched")
        checkEqual(result.directoryCount, resultDirs, "old directory count untouched")
        checkEqual(fresh.root.allocatedSize, freshAllocated, "fresh result untouched")
        checkEqual(fresh.directoryCount, freshDirs, "fresh directory count untouched")
        check(fresh.node(id: sub.id) === freshRootIDNode && freshRootIDNode != nil, "colliding id in fresh result still live")
        check(!freshSub.isRemoved, "foreign node not marked removed")
        // A node that was already removed from the old result is also rejected
        // by the new result even though its id now belongs to a live node.
        check(!fresh.remove(sub), "node removed from an older result is rejected")
        checkEqual(fresh.root.allocatedSize, freshAllocated, "fresh result still untouched")
    } else {
        check(false, "fresh fixture has sub")
    }
    let bounds = CGRect(x: 0, y: 0, width: 900, height: 640)
    let items = TreemapLayoutEngine.layout(node: fresh.root, in: bounds, maxDepth: 3)
    check(!items.isEmpty, "treemap has items")
    let top = items.filter { $0.depth == 0 }
    checkEqual(top.count, 3)
    for i in 0..<top.count {
        check(bounds.insetBy(dx: -0.5, dy: -0.5).contains(top[i].rect), "top cell inside bounds")
        for j in (i + 1)..<top.count {
            check(!top[i].rect.intersects(top[j].rect.insetBy(dx: 0.5, dy: 0.5)), "top cells don't overlap")
        }
    }
    if let subCell = items.first(where: { $0.name == "sub" && $0.depth == 0 }) {
        check(subCell.isDirectory && subCell.hasChildren && subCell.headerHeight > 0, "sub cell has children/header")
        let subChildren = items.filter { $0.depth == 1 && $0.topIndex == subCell.topIndex }
        checkEqual(Set(subChildren.map { $0.name }), Set(["b.bin", "deep"]))
        for child in subChildren {
            check(subCell.rect.insetBy(dx: -0.1, dy: -0.1).contains(child.rect), "child inside parent")
        }
    } else {
        check(false, "sub cell missing")
    }
    checkEqual(Set(items.map { $0.id }).count, items.count, "treemap ids unique")
    for item in items where item.nodeID >= 0 {
        check(fresh.node(id: item.nodeID) != nil, "treemap node id valid")
    }

    // Sunburst
    let arcs = SunburstLayoutEngine.layout(root: fresh.root, maxDepth: 4)
    check(!arcs.isEmpty, "sunburst has arcs")
    let topArcs = arcs.filter { $0.depth == 0 }
    checkEqual(topArcs.first?.name, "sub")
    for arc in arcs {
        check(arc.startAngle >= 0 && arc.endAngle <= Double.pi * 2 + 0.0001, "arc angle bounds")
        check(arc.endAngle > arc.startAngle, "arc positive span")
        check(arc.depth <= 3, "arc depth <= 3")
    }
    for depth in 0..<4 {
        let ring = arcs.filter { $0.depth == depth }.sorted { $0.startAngle < $1.startAngle }
        if ring.count > 1 {
            for i in 1..<ring.count {
                check(ring[i].startAngle >= ring[i - 1].endAngle - 0.0001, "arcs don't overlap at depth \(depth)")
            }
        }
    }
    if let subArc = topArcs.first(where: { $0.name == "sub" }) {
        let nested = arcs.filter { $0.depth == 1 && $0.topIndex == subArc.topIndex }
        checkEqual(Set(nested.map { $0.name }), Set(["b.bin", "deep"]))
    }
    let covered = topArcs.reduce(0.0) { $0 + $1.span }
    check(covered < Double.pi * 2 && covered > Double.pi * 1.8, "sunburst top coverage")

    // Missing path failure
    var startFailed = false
    let missingTask = DiskScanTask.start(rootPath: "/path/that/does/not/exist", displayName: "x", progress: { _ in }) { result in
        if case .failure(.startFailed) = result { startFailed = true }
    }
    check(missingTask == nil, "missing path returns nil task")
    _ = pump(until: { startFailed }, timeout: 2)
    check(startFailed, "missing path reports startFailed")
}

// MARK: - Synthetic aggregate tree

section("Synthetic trees (aggregation & zero-size)")
do {
    let root = try makeFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    guard let result = scanSync(root.path) else { exit(1) }
    let flat = TreemapLayoutEngine.layout(node: result.root, in: CGRect(x: 0, y: 0, width: 100, height: 100), maxDepth: 1)
    check(flat.allSatisfy { $0.depth == 0 }, "maxDepth 1 only top level")
    let emptyNode = FileNode(id: 999, name: "empty", flags: FileNodeFlags.directory, errorCode: 0, depth: 0,
                             logicalSize: 0, allocatedSize: 0, fileCount: 0, ownLogicalSize: 0, ownAllocatedSize: 0,
                             parent: nil, rootURL: nil)
    check(TreemapLayoutEngine.layout(node: emptyNode, in: CGRect(x: 0, y: 0, width: 300, height: 200)).isEmpty, "empty layout")
    check(SunburstLayoutEngine.layout(root: emptyNode).isEmpty, "empty sunburst")

    // Many children are folded into a synthetic aggregate cell whose size is
    // the exact sum of the tail.
    let wideRoot = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("disklens-wide-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: wideRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: wideRoot) }
    for i in 1...50 {
        let url = wideRoot.appendingPathComponent(String(format: "file%02d.bin", i))
        try Data(count: i * 1000).write(to: url)
    }
    guard let wideResult = scanSync(wideRoot.path) else { exit(1) }
    let wideTotal = wideResult.root.allocatedSize
    let sortedSizes = wideResult.root.childrenSortedBySize().map { $0.size }
    checkEqual(sortedSizes.count, 50, "wide fixture has 50 files")

    let wideItems = TreemapLayoutEngine.layout(node: wideResult.root, in: CGRect(x: 0, y: 0, width: 800, height: 600))
    let wideTop = wideItems.filter { $0.depth == 0 }
    checkEqual(wideTop.count, 28, "top-level limit folds the tail")
    checkEqual(Set(wideTop.map { $0.id }).count, wideTop.count, "aggregate ids are unique")
    checkEqual(wideTop.reduce(UInt64(0)) { $0 + $1.size }, wideTotal, "top sizes conserve total")
    if let aggregate = wideTop.last(where: { $0.isAggregate }) {
        check(aggregate.name.hasPrefix("其他 "), "aggregate name")
        check(aggregate.nodeID < 0, "aggregate uses negative synthetic id")
        checkEqual(aggregate.size, sortedSizes.suffix(23).reduce(UInt64(0)) { $0 + $1 }, "aggregate size")
        check(!aggregate.hasChildren, "aggregate is a leaf")
    } else {
        check(false, "aggregate cell missing")
    }
    let wideArcs = SunburstLayoutEngine.layout(root: wideResult.root, maxDepth: 4)
    let wideTopArcs = wideArcs.filter { $0.depth == 0 }
    checkEqual(wideTopArcs.count, 17, "sunburst top-level limit")
    if let aggregateArc = wideTopArcs.last(where: { $0.isAggregate }) {
        checkEqual(aggregateArc.size, sortedSizes.suffix(34).reduce(UInt64(0)) { $0 + $1 }, "sunburst aggregate size")
    } else {
        check(false, "sunburst aggregate missing")
    }
}

// MARK: - Largest files selection

section("Largest files selection")
do {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("disklens-topk-\(UUID().uuidString)", isDirectory: true)
    let fm = FileManager.default
    let nested = root.appendingPathComponent("nested", isDirectory: true)
    try fm.createDirectory(at: nested, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    // 240 files with only 7 distinct sizes produce many ties on allocated size;
    // the heap has to fall back to name ordering exactly like the old full sort.
    for i in 0..<240 {
        let bytes = ((i * 37) % 7 + 1) * 4096
        try Data(count: bytes).write(to: root.appendingPathComponent(String(format: "f%03d.bin", i)))
    }
    for i in 0..<12 {
        try Data(count: (i + 1) * 8192).write(to: nested.appendingPathComponent("n\(i).bin"))
    }
    try Data(count: 100_000).write(to: root.appendingPathComponent(".hidden-big"))
    try Data(count: 0).write(to: root.appendingPathComponent("zero.bin"))

    guard let result = scanSync(root.path) else { exit(1) }

    // Reference implementation: collect the subtree by brute force and sort.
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
        checkEqual(got.map { $0.id }, expected.map { $0.id }, "heap top-\(limit) matches full sort")
    }
    checkEqual(result.largestFiles(in: result.root, limit: 400).count, 253, "limit above file count returns every file")
    check(result.largestFiles(in: result.root, limit: 400).allSatisfy { !$0.isDirectory && $0.size > 0 }, "only non-empty files")

    let visible = result.largestFiles(in: result.root, limit: 400, includeHidden: false)
    check(!visible.contains { $0.name == ".hidden-big" }, "hidden files excluded when requested")
    checkEqual(visible.map { $0.id }, bruteForce(result.root, limit: 400, includeHidden: false).map { $0.id }, "hidden filter matches full sort")
    checkEqual(result.largestFiles(in: result.root, limit: 5, includeHidden: false).first?.name, "n11.bin", "largest visible file when hidden files are excluded")
    checkEqual(result.largestFiles(in: result.root, limit: 5).first?.name, ".hidden-big", "hidden file ranks first when included")

    guard let nestedNode = result.node(atPath: nested.path) else { exit(1) }
    let nestedGot = result.largestFiles(in: nestedNode, limit: 50)
    checkEqual(nestedGot.map { $0.id }, bruteForce(nestedNode, limit: 50, includeHidden: true).map { $0.id }, "nested scope matches full sort")
    checkEqual(nestedGot.count, 12, "nested scope count")
    checkEqual(result.largestFiles(in: result.root, limit: 3).map { $0.name }, result.largestFiles(in: result.root, limit: 10).prefix(3).map { $0.name }, "prefix of a larger limit is stable")
    checkEqual(result.largestFiles(in: result.root, limit: 0).count, 0, "zero limit")
}

// MARK: - Scoped search

section("Scoped search")
do {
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

    guard let result = scanSync(root.path),
          let albumNode = result.node(atPath: album.path),
          let nestedNode = result.node(atPath: nested.path),
          let chineseNode = result.node(atPath: chinese.path),
          let photoFile = result.node(atPath: root.appendingPathComponent("Photo.PNG").path) else {
        print("  ✗ search fixture scan failed")
        exit(1)
    }

    // Global scope (scan root) is case-insensitive and ordered by size descending.
    checkEqual(result.search("photo").map { $0.name }, ["Photo.PNG", "PHOTO-RAW.dng", "photo-copy.png", "photo-small.png"], "global search order")
    checkEqual(result.search("PHOTO", limit: 2).map { $0.name }, ["Photo.PNG", "PHOTO-RAW.dng"], "global search honors limit")
    checkEqual(result.search("photo", in: result.root).map { $0.id }, result.search("photo").map { $0.id }, "root scope equals global search")

    // Breadcrumb scope: only descendants of the folder are searched.
    checkEqual(result.search("photo", in: albumNode).map { $0.name }, ["PHOTO-RAW.dng", "photo-small.png"], "album scope")
    checkEqual(result.search("PHOTO", in: albumNode).map { $0.name }, ["PHOTO-RAW.dng", "photo-small.png"], "ASCII query is case-insensitive in scope")
    checkEqual(result.search("photo", in: nestedNode).map { $0.name }, ["PHOTO-RAW.dng"], "nested scope")
    check(result.search("album", in: albumNode).isEmpty, "scope folder itself is never a hit")
    checkEqual(result.search("album", in: result.root).map { $0.name }, ["album"], "child folder matches from its parent scope")
    checkEqual(result.search("photo", in: albumNode, limit: 1).map { $0.name }, ["PHOTO-RAW.dng"], "scoped limit")

    // Non-ASCII queries use Foundation's case/diacritic-insensitive matching.
    checkEqual(result.search("报告").map { $0.name }, ["报告-2026.pdf", "报告备份.pdf"], "CJK query global order")
    checkEqual(result.search("报告", in: chineseNode).map { $0.name }, ["报告备份.pdf"], "CJK query scoped")
    check(result.search("报告", in: albumNode).isEmpty, "CJK query with no hits in scope")
    checkEqual(Set(result.search("café").map { $0.name }), Set(["café.txt", "cafe.txt"]), "diacritic-insensitive query")
    check(result.search("café", in: albumNode).isEmpty, "diacritic query scoped")

    // Degenerate inputs.
    check(result.search("   ", in: albumNode).isEmpty, "blank query")
    check(result.search("photo", in: albumNode, limit: 0).isEmpty, "zero limit")
    check(result.search("photo", in: photoFile).isEmpty, "file as scope yields no hits")
    check(result.search("photo", in: nestedNode).allSatisfy { $0 !== nestedNode }, "scope folder excluded")
    if let otherResult = scanSync(root.path) {
        check(otherResult.search("photo", in: albumNode).isEmpty, "folder from another result is rejected")
        checkEqual(otherResult.search("photo", in: otherResult.root).count, 4, "other result still searches its own tree")
    }

    // Removed subtrees disappear from scoped and global searches.
    check(result.remove(albumNode), "remove album")
    check(result.search("photo", in: albumNode).isEmpty, "removed scope folder yields no hits")
    checkEqual(result.search("photo").map { $0.name }, ["Photo.PNG", "photo-copy.png"], "global search skips removed subtree")
    checkEqual(result.search("photo", in: result.root).map { $0.name }, ["Photo.PNG", "photo-copy.png"], "root-scoped search skips removed subtree")
}

// MARK: - File type statistics

section("File type statistics")
do {
    // Name classification is case-insensitive, uses only the final extension
    // and never treats dotfiles or names without an extension as typed files.
    checkEqual(FileCategory.classify(fileName: "Photo.HEIC"), .images, "image extension is case-insensitive")
    checkEqual(FileCategory.classify(fileName: "clip.M2TS"), .video, "video extension")
    checkEqual(FileCategory.classify(fileName: "song.flac"), .audio, "audio extension")
    checkEqual(FileCategory.classify(fileName: "report.pdf"), .documents, "document extension")
    checkEqual(FileCategory.classify(fileName: "main.swift"), .code, "code extension")
    checkEqual(FileCategory.classify(fileName: "archive.tar.zst"), .archives, "last extension wins")
    checkEqual(FileCategory.classify(fileName: "installer.DMG"), .diskImages, "disk image extension")
    checkEqual(FileCategory.classify(fileName: "README"), .other, "missing extension")
    checkEqual(FileCategory.classify(fileName: ".bashrc"), .other, "dotfile without extension")
    checkEqual(FileCategory.classify(fileName: "file."), .other, "trailing dot")
    checkEqual(FileCategory.classify(fileName: "font.ttf"), .other, "unknown extension")

    let builder = SyntheticTreeBuilder(path: "/Users/tester")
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
    checkEqual(stats.totalBytes, 12_000, "statistics count every non-empty byte")
    checkEqual(stats.totalBytes, result.totalAllocated, "statistics bytes match the scan total")
    checkEqual(stats.totalItems, 11, "statistics count files and packages, not directories")
    checkEqual(stats.limitPerCategory, FileTypeAnalyzer.defaultLimitPerCategory, "default per-category limit")
    checkEqual(stats.breakdowns.map { $0.category },
               [.applications, .archives, .images, .video, .documents,
                .diskImages, .code, .audio, .other],
               "categories sorted by bytes, then fixed order")
    checkClose(stats.breakdowns.reduce(0.0) { $0 + $1.share }, 1.0,
               accuracy: 0.0001, "category shares sum to 1")
    checkEqual(stats.breakdown(for: .images)?.bytes, 1_500, "image bytes")
    checkEqual(stats.breakdown(for: .images)?.itemCount, 2, "zero-byte image ignored")
    checkEqual(stats.breakdown(for: .images)?.topItems.map { $0.id }, [photo.id, raw.id],
               "image top items ordered by size")
    checkEqual(stats.breakdown(for: .other)?.bytes, 150, "other bytes")
    checkEqual(stats.breakdown(for: .other)?.topItems.map { $0.id }, [readme.id, dotfile.id],
               "other top items")
    checkEqual(stats.breakdown(for: .documents)?.topItems.first?.id, document.id, "document item")
    checkEqual(stats.breakdown(for: .code)?.topItems.first?.id, code.id, "code item")
    checkEqual(stats.breakdown(for: .archives)?.topItems.first?.id, archive.id, "archive item")
    checkEqual(stats.breakdown(for: .diskImages)?.topItems.first?.id, diskImage.id, "disk image item")
    checkEqual(stats.breakdown(for: .video)?.topItems.first?.id, video.id, "video item")
    checkEqual(stats.breakdown(for: .audio)?.topItems.first?.id, audio.id, "audio item")
    let applications = stats.breakdown(for: .applications)
    checkEqual(applications?.bytes, safari.size, "package counts once by its rolled-up size")
    checkEqual(applications?.itemCount, 1, "package is a single application item")
    check(applications?.topItems.first === safari, "package node is the application top item")
    check(FileCategory.classify(node: safari) == .applications, "package node classification")
    check(!stats.breakdowns.flatMap { $0.topItems }.contains { $0 === safariBinary || $0 === safariIcon },
          "package contents are not counted a second time")
    check(!stats.breakdowns.flatMap { $0.topItems }.contains { $0 === zeroPhoto },
          "zero-byte files never become top items")

    let repeated = FileTypeAnalyzer.statistics(for: result)
    checkEqual(repeated.breakdowns.map { $0.category }, stats.breakdowns.map { $0.category },
               "category statistics are deterministic")
    checkEqual(repeated.breakdowns.flatMap { $0.topItems.map { $0.id } },
               stats.breakdowns.flatMap { $0.topItems.map { $0.id } },
               "top items are deterministic")

    check(result.remove(archive), "remove an archived file")
    let afterRemoval = FileTypeAnalyzer.statistics(for: result)
    check(afterRemoval.breakdown(for: .archives) == nil, "empty category disappears after removal")
    checkEqual(afterRemoval.totalBytes, 10_000, "removal lowers type totals")
    checkEqual(afterRemoval.totalItems, 10, "removal lowers type item count")
    checkEqual(afterRemoval.totalBytes, result.totalAllocated, "removal keeps type totals in sync")

    // Per-category limits keep the largest items and break ties by node id.
    let tieBuilder = SyntheticTreeBuilder(path: "/tmp/insight-ties")
    let firstTie = tieBuilder.addFile("b.unknown", size: 500)
    let secondTie = tieBuilder.addFile("a.unknown", size: 500)
    let bigger = tieBuilder.addFile("c.unknown", size: 900)
    let tieResult = tieBuilder.result()
    let limited = FileTypeAnalyzer.statistics(for: tieResult, limitPerCategory: 2)
    checkEqual(limited.breakdown(for: .other)?.topItems.map { $0.id }, [bigger.id, firstTie.id],
               "per-category limit and id tie-break")
    check(!limited.breakdown(for: .other)!.topItems.contains { $0 === secondTie },
          "larger tie id is dropped from the category")
    checkEqual(limited.breakdown(for: .other)?.itemCount, 3, "limit does not change item count")
    let unlimited = FileTypeAnalyzer.statistics(for: tieResult, limitPerCategory: 0)
    check(unlimited.breakdowns.allSatisfy { $0.topItems.isEmpty }, "zero limit keeps no top items")
    checkEqual(unlimited.limitPerCategory, 0, "zero limit is reported")

    let emptyStats = FileTypeAnalyzer.statistics(for: SyntheticTreeBuilder(path: "/tmp/insight-empty").result())
    check(emptyStats.isEmpty, "empty scan has no categories")
    checkEqual(emptyStats.totalBytes, 0, "empty scan has no bytes")
    checkEqual(emptyStats.totalItems, 0, "empty scan has no items")
    checkEqual(emptyStats.breakdowns.count, 0, "empty scan has no breakdowns")
}

// MARK: - Time filters

section("Time filters")
do {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 86_400
    let oldTime = now.addingTimeInterval(-400 * day)
    let builder = SyntheticTreeBuilder(path: "/Users/tester")

    let recent7Boundary = builder.addFile("recent-7-boundary.png", size: 100,
                                          modifiedAt: now.addingTimeInterval(-7 * day))
    let recent7Inside = builder.addFile("recent-7-inside.png", size: 900,
                                        modifiedAt: now.addingTimeInterval(-(7 * day - 1)))
    let recent7Outside = builder.addFile("recent-8.png", size: 500,
                                         modifiedAt: now.addingTimeInterval(-(7 * day + 1)))
    let recent30Inside = builder.addFile("recent-30.png", size: 200,
                                         modifiedAt: now.addingTimeInterval(-30 * day))
    let recent30Outside = builder.addFile("recent-31.png", size: 250,
                                          modifiedAt: now.addingTimeInterval(-(30 * day + 1)))
    let halfYearBoundary = builder.addFile("half-year-boundary.png", size: 300,
                                           modifiedAt: now.addingTimeInterval(-180 * day))
    let olderHalfYear = builder.addFile("older-half-year.png", size: 350,
                                        modifiedAt: now.addingTimeInterval(-(180 * day + 1)))
    let yearBoundary = builder.addFile("year-boundary.png", size: 400,
                                       modifiedAt: now.addingTimeInterval(-365 * day))
    let olderYear = builder.addFile("older-year.png", size: 110_000_000,
                                    modifiedAt: now.addingTimeInterval(-(365 * day + 1)))
    let largeExact = builder.addFile("large-exact.png", size: 100_000_000,
                                     modifiedAt: now.addingTimeInterval(-(365 * day + 2)))
    let largeRecent = builder.addFile("large-recent.png", size: 200_000_000,
                                      modifiedAt: now.addingTimeInterval(-10 * day))
    let noModification = builder.addFile("no-mtime.png", size: 120_000_000, modifiedAt: nil)
    let zeroOld = builder.addFile("zero-old.png", size: 0, modifiedAt: oldTime)
    let oldDirectory = builder.addDirectory("OldFolder", modifiedAt: oldTime)
    let removedOld = builder.addFile("removed-old.png", size: 120_000_000, modifiedAt: oldTime)
    let result = builder.result()
    check(result.remove(removedOld), "remove a time fixture file")

    // Exact boundaries: recent windows are inclusive, "older than" windows are
    // strict, and large-and-old requires both conditions strictly.
    check(FileTimeQuery.matches(recent7Boundary, filter: .recent7Days, now: now),
          "7-day boundary is inclusive")
    check(!FileTimeQuery.matches(recent7Outside, filter: .recent7Days, now: now),
          "just outside 7 days")
    check(FileTimeQuery.matches(recent30Inside, filter: .recent30Days, now: now),
          "30-day boundary is inclusive")
    check(!FileTimeQuery.matches(recent30Outside, filter: .recent30Days, now: now),
          "just outside 30 days")
    check(!FileTimeQuery.matches(halfYearBoundary, filter: .olderThan180Days, now: now),
          "180-day boundary is not older")
    check(FileTimeQuery.matches(olderHalfYear, filter: .olderThan180Days, now: now),
          "just older than 180 days")
    check(!FileTimeQuery.matches(yearBoundary, filter: .olderThanOneYear, now: now),
          "365-day boundary is not older")
    check(FileTimeQuery.matches(olderYear, filter: .olderThanOneYear, now: now),
          "just older than a year")
    check(!FileTimeQuery.matches(largeExact, filter: .largeAndOld, now: now),
          "exactly 100 MB is not large")
    check(FileTimeQuery.matches(olderYear, filter: .largeAndOld, now: now),
          "large and old matches")
    check(FileTimeQuery.matches(largeExact, filter: .largeAndOld, now: now,
                                largeFileMinimumSize: 99_000_000),
          "large threshold is injectable")
    check(!FileTimeQuery.matches(noModification, filter: .recent30Days, now: now),
          "missing modification time never matches")
    check(!FileTimeQuery.matches(zeroOld, filter: .olderThanOneYear, now: now),
          "zero-byte file never matches")
    check(!FileTimeQuery.matches(oldDirectory, filter: .olderThanOneYear, now: now),
          "directories never match")
    check(!FileTimeQuery.matches(removedOld, filter: .olderThanOneYear, now: now),
          "removed files never match")

    let recent7 = FileTimeQuery.files(.recent7Days, in: result, now: now)
    checkEqual(recent7.files.map { $0.id }, [recent7Inside.id, recent7Boundary.id],
               "recent 7 days ranking")
    checkEqual(recent7.totalBytes, 1_000, "recent 7 days total")
    checkEqual(recent7.totalCount, 2, "recent 7 days count")
    check(!recent7.isTruncated, "recent 7 days not truncated")

    let recent30 = FileTimeQuery.files(.recent30Days, in: result, now: now)
    checkEqual(recent30.files.map { $0.id },
               [largeRecent.id, recent7Inside.id, recent7Outside.id, recent30Inside.id, recent7Boundary.id],
               "recent 30 days ranking")
    checkEqual(recent30.totalBytes, 200_001_700, "recent 30 days total")
    checkEqual(recent30.totalCount, 5, "recent 30 days count")

    let olderHalf = FileTimeQuery.files(.olderThan180Days, in: result, now: now)
    checkEqual(olderHalf.files.map { $0.id },
               [olderYear.id, largeExact.id, yearBoundary.id, olderHalfYear.id],
               "older than 180 days ranking")
    checkEqual(olderHalf.totalBytes, 210_000_750, "older than 180 days total")
    checkEqual(olderHalf.totalCount, 4, "older than 180 days count")

    let olderYearResult = FileTimeQuery.files(.olderThanOneYear, in: result, now: now)
    checkEqual(olderYearResult.files.map { $0.id }, [olderYear.id, largeExact.id],
               "older than a year ranking")
    checkEqual(olderYearResult.totalBytes, 210_000_000, "older than a year total")
    checkEqual(olderYearResult.totalCount, 2, "older than a year count")

    let largeAndOld = FileTimeQuery.files(.largeAndOld, in: result, now: now)
    checkEqual(largeAndOld.files.map { $0.id }, [olderYear.id], "large and old ranking")
    checkEqual(largeAndOld.totalBytes, 110_000_000, "large and old total")
    checkEqual(largeAndOld.totalCount, 1, "large and old count")

    let limited = FileTimeQuery.files(.olderThan180Days, in: result, now: now, limit: 1)
    checkEqual(limited.files.map { $0.id }, [olderYear.id], "time query honors limit")
    checkEqual(limited.totalBytes, 210_000_750, "limit does not change total bytes")
    checkEqual(limited.totalCount, 4, "limit does not change total count")
    check(limited.isTruncated, "limited result reports truncation")

    let zeroLimit = FileTimeQuery.files(.olderThan180Days, in: result, now: now, limit: 0)
    check(zeroLimit.files.isEmpty, "zero limit keeps no files")
    checkEqual(zeroLimit.totalBytes, 210_000_750, "zero limit keeps total bytes")
    checkEqual(zeroLimit.totalCount, 4, "zero limit keeps total count")
    check(zeroLimit.isTruncated, "zero limit reports truncation")

    let repeated = FileTimeQuery.files(.olderThan180Days, in: result, now: now)
    checkEqual(repeated.files.map { $0.id }, olderHalf.files.map { $0.id },
               "time query is deterministic")

    check(result.remove(largeExact), "remove an old large file")
    let afterRemoval = FileTimeQuery.files(.olderThanOneYear, in: result, now: now)
    checkEqual(afterRemoval.files.map { $0.id }, [olderYear.id], "removal updates time query")
    checkEqual(afterRemoval.totalBytes, 110_000_000, "removal updates time totals")
    checkEqual(afterRemoval.totalCount, 1, "removal updates time count")

    // Size ties fall back to the smaller node id, and totals cover matches
    // beyond the displayed limit.
    let tieBuilder = SyntheticTreeBuilder(path: "/tmp/time-ties")
    let firstTie = tieBuilder.addFile("b.bin", size: 500, modifiedAt: oldTime)
    let secondTie = tieBuilder.addFile("a.bin", size: 500, modifiedAt: oldTime)
    let bigger = tieBuilder.addFile("c.bin", size: 600, modifiedAt: oldTime)
    let tieResult = FileTimeQuery.files(.olderThanOneYear, in: tieBuilder.result(),
                                        now: now, limit: 2)
    checkEqual(tieResult.files.map { $0.id }, [bigger.id, firstTie.id],
               "time query size and id tie-break")
    checkEqual(tieResult.totalBytes, 1_600, "time query total across all matches")
    checkEqual(tieResult.totalCount, 3, "time query count across all matches")
    check(tieResult.isTruncated, "time query truncation with ties")
    check(!tieResult.files.contains { $0 === secondTie }, "larger tie id is dropped first")
}

// MARK: - File insights (real fixture)

section("File insights (fixture)")
do {
    let now = Date()
    let day: TimeInterval = 86_400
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
    setModificationTime(recentPhoto.path, to: now)
    setModificationTime(codeFile.path, to: now.addingTimeInterval(-2 * day))
    setModificationTime(oldMovie.path, to: now.addingTimeInterval(-400 * day))
    setModificationTime(infoPlist.path, to: now.addingTimeInterval(-500 * day))
    setModificationTime(icon.path, to: now.addingTimeInterval(-400 * day))
    setModificationTime(pictures.path, to: now.addingTimeInterval(-400 * day))

    guard let result = scanSync(root.path),
          let appNode = result.node(atPath: app.path),
          let recentPhotoNode = result.node(atPath: recentPhoto.path),
          let codeFileNode = result.node(atPath: codeFile.path),
          let oldMovieNode = result.node(atPath: oldMovie.path),
          let infoNode = result.node(atPath: infoPlist.path),
          let iconNode = result.node(atPath: icon.path) else {
        print("  ✗ insights fixture scan failed")
        exit(1)
    }

    let stats = FileTypeAnalyzer.statistics(for: result)
    checkEqual(stats.totalBytes, result.totalAllocated, "fixture type bytes match scan total")
    checkEqual(stats.totalItems, 4, "fixture counts files and the app package once")
    let applications = stats.breakdown(for: .applications)
    checkEqual(applications?.bytes, appNode.size, "fixture package rolls up its contents")
    checkEqual(applications?.itemCount, 1, "fixture package is one item")
    check(applications?.topItems.first === appNode, "fixture package is the application top item")
    checkEqual(stats.breakdown(for: .images)?.topItems.map { $0.id }, [recentPhotoNode.id],
               "fixture package image is not counted as a loose image")
    checkEqual(stats.breakdown(for: .video)?.topItems.map { $0.id }, [oldMovieNode.id],
               "fixture video item")
    checkEqual(stats.breakdown(for: .code)?.topItems.map { $0.id }, [codeFileNode.id],
               "fixture code item")
    check(stats.breakdown(for: .other) == nil, "fixture zero-byte file is ignored")

    let recent = FileTimeQuery.files(.recent7Days, in: result, now: now)
    checkEqual(Set(recent.files.map { $0.name }), Set(["recent.jpg", "main.swift"]),
               "fixture recent files")
    checkEqual(recent.totalCount, 2, "fixture recent count")

    let old = FileTimeQuery.files(.olderThanOneYear, in: result, now: now)
    checkEqual(Set(old.files.map { $0.name }), Set(["old.mov", "Info.plist", "icon.png"]),
               "fixture old files include package contents")
    checkEqual(old.totalCount, 3, "fixture old count")
    checkEqual(old.totalBytes, oldMovieNode.size + infoNode.size + iconNode.size,
               "fixture old total")
    check(FileTimeQuery.files(.largeAndOld, in: result, now: now).files.isEmpty,
          "fixture has no large old files")

    check(result.remove(appNode), "fixture remove app package")
    let afterRemoval = FileTypeAnalyzer.statistics(for: result)
    check(afterRemoval.breakdown(for: .applications) == nil, "fixture application category disappears")
    checkEqual(afterRemoval.totalBytes, result.totalAllocated, "fixture type totals stay in sync")
    checkEqual(afterRemoval.totalItems, 3, "fixture package contents are removed too")
    let oldAfterRemoval = FileTimeQuery.files(.olderThanOneYear, in: result, now: now)
    checkEqual(oldAfterRemoval.files.map { $0.id }, [oldMovieNode.id],
               "fixture removing a package removes its contents from time queries")
    checkEqual(oldAfterRemoval.totalCount, 1, "fixture time count after package removal")
}

// MARK: - Scan snapshots

section("Scan snapshots")
do {
    let builder = SyntheticTreeBuilder(path: "/tmp/disklens-snapshot-root")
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
    checkEqual(snapshot.id, snapshotID, "snapshot keeps explicit id")
    checkEqual(snapshot.formatVersion, ScanSnapshot.currentFormatVersion, "snapshot format version")
    checkEqual(snapshot.createdAt, created, "snapshot uses explicit createdAt")
    checkEqual(snapshot.rootPath, builder.rootURL.path, "snapshot stores standardized root path")
    checkEqual(snapshot.displayName, "Snapshot Home", "snapshot display name")
    checkEqual(snapshot.totalAllocated, result.totalAllocated, "snapshot allocated total")
    checkEqual(snapshot.totalLogical, result.totalLogical, "snapshot logical total")
    checkEqual(snapshot.totalAllocated, 5_040, "snapshot fixture total")
    checkEqual(snapshot.fileCount, result.fileCount, "snapshot file count")
    checkEqual(snapshot.directoryCount, result.directoryCount, "snapshot directory count")
    checkEqual(snapshot.skippedCount, 7, "snapshot carries skipped count")

    checkEqual(snapshot.categories.map { $0.category },
               [.images, .documents, .diskImages, .other], "snapshot category order is fixed")
    checkEqual(snapshot.categories.map { $0.bytes }, [500, 340, 4_000, 200], "snapshot category bytes")
    checkEqual(snapshot.categories.map { $0.itemCount }, [1, 2, 1, 1], "snapshot category item counts")

    checkEqual(snapshot.directories.map { $0.path },
               ["Docs", "Empty", "Media", "Nested", "Nested/Deep", "Nested/Deep/large"],
               "snapshot directories include depth-1 and above-threshold folders only")
    checkEqual(snapshot.directories.first(where: { $0.path == "Media" })?.allocatedSize, 740,
               "snapshot directory rolls up nested files")
    checkEqual(snapshot.directories.first(where: { $0.path == "Media" })?.fileCount, 3,
               "snapshot directory file count")
    check(!snapshot.directories.contains(where: { $0.path == "Media/Sub" }),
          "below-threshold nested directory is omitted")
    checkEqual(snapshot.directoriesTruncated, false, "full directory list is not truncated")

    checkEqual(snapshot.largestFiles.map { $0.path },
               ["Nested/Deep/large/data.iso", "Media/photo.jpg", "Docs/report.pdf",
                "Media/raw.bin", "Media/Sub/tiny.txt"],
               "snapshot largest files are ordered by size")
    checkEqual(snapshot.largestFiles.first?.allocatedSize, 4_000, "largest file size")
    checkEqual(snapshot.largestFiles.first?.modifiedAt, t3, "largest file modification time")
    checkEqual(snapshot.filesTruncated, false, "full file list is not truncated")

    let limited = ScanSnapshot.capture(from: result, 
                                       directoryMinimumSize: 1_000,
                                       directoryLimit: 3,
                                       largestFileLimit: 2)
    checkEqual(limited.directories.map { $0.path },
               ["Docs", "Media", "Nested"],
               "directory limit keeps the largest depth-1 directories first")
    checkEqual(limited.directoriesTruncated, true, "truncated directory list is flagged")
    checkEqual(limited.largestFiles.map { $0.path },
               ["Nested/Deep/large/data.iso", "Media/photo.jpg"],
               "file limit keeps the largest files")
    checkEqual(limited.filesTruncated, true, "truncated file list is flagged")

    let prioritized = ScanSnapshot.capture(from: result,
                                           directoryMinimumSize: 1_000,
                                           directoryLimit: 5,
                                           largestFileLimit: 2)
    checkEqual(prioritized.directories.map { $0.path },
               ["Docs", "Empty", "Media", "Nested", "Nested/Deep"],
               "remaining directory slots go to the largest nested directories")
    checkEqual(prioritized.directoriesTruncated, true, "nested candidates beyond the cap are flagged")

    let depthOneFit = ScanSnapshot.capture(from: result,
                                           directoryMinimumSize: 1_000,
                                           directoryLimit: 4,
                                           largestFileLimit: 2)
    checkEqual(depthOneFit.directories.map { $0.path },
               ["Docs", "Empty", "Media", "Nested"],
               "all depth-1 directories fit before nested candidates")
    checkEqual(depthOneFit.directoriesTruncated, true, "nested candidates are truncated when no slot remains")

    let emptyLists = ScanSnapshot.capture(from: result,
                                          directoryMinimumSize: 1_000,
                                          directoryLimit: 0,
                                          largestFileLimit: 0)
    check(emptyLists.directories.isEmpty, "zero directory limit keeps none")
    check(emptyLists.largestFiles.isEmpty, "zero file limit keeps none")
    checkEqual(emptyLists.directoriesTruncated, true, "zero directory limit is flagged truncated")
    checkEqual(emptyLists.filesTruncated, true, "zero file limit is flagged truncated")

    let emptyBuilder = SyntheticTreeBuilder(path: "/tmp/disklens-snapshot-empty")
    let emptySnapshot = ScanSnapshot.capture(from: emptyBuilder.result(createdAt: created),
                                             directoryMinimumSize: 1_000)
    check(emptySnapshot.categories.isEmpty, "empty tree has no categories")
    check(emptySnapshot.directories.isEmpty, "empty tree has no directories")
    check(emptySnapshot.largestFiles.isEmpty, "empty tree has no largest files")
    checkEqual(emptySnapshot.directoriesTruncated, false, "empty tree directories not truncated")
    checkEqual(emptySnapshot.filesTruncated, false, "empty tree files not truncated")
    checkEqual(emptySnapshot.createdAt, created, "capture defaults to scan createdAt")
}

section("Snapshot comparison")
do {
    let t1 = Date(timeIntervalSince1970: 1_700_000_000)
    let t2 = Date(timeIntervalSince1970: 1_700_000_100)

    func makeSnapshot(root: String, total: UInt64, files: Int, dirs: Int,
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
    checkEqual(comparison.totalDelta, 600, "comparison total delta")
    checkEqual(comparison.fileCountDelta, 3, "comparison file count delta")
    checkEqual(comparison.directoryCountDelta, 1, "comparison directory count delta")
    checkEqual(comparison.isSameRoot, true, "same root comparison")
    checkEqual(comparison.hasChanges, true, "comparison reports changes")

    checkEqual(comparison.categoryDeltas.map { $0.category }, [.code, .images, .documents],
               "category deltas ordered by absolute change")
    checkEqual(comparison.categoryDeltas.map { $0.delta }, [500, 200, -100],
               "category delta values")
    checkEqual(comparison.categoryDeltas.first?.previousBytes, 0, "new category baseline")

    checkEqual(comparison.folderIncreases.map { $0.path }, ["New", "Docs"],
               "folder increases ordered by delta and limited")
    checkEqual(comparison.folderIncreases.map { $0.delta }, [350, 250],
               "folder increase deltas")
    checkEqual(comparison.folderIncreases.first?.isAdded, true, "new folder marked added")
    checkEqual(comparison.folderIncreases.first?.isApproximate, true, "added folder is approximate")
    checkEqual(comparison.folderIncreases.last?.isApproximate, false, "present folder is exact")
    checkEqual(comparison.folderDecreases.map { $0.path }, ["Media", "Old"],
               "folder decreases ordered by delta and limited")
    checkEqual(comparison.folderDecreases.map { $0.delta }, [-200, -100],
               "folder decrease deltas")
    checkEqual(comparison.folderDecreases.last?.isRemoved, true, "missing folder marked removed")

    checkEqual(comparison.fileIncreases.map { $0.path }, ["a.bin", "c.bin"],
               "file increases ordered by delta and limited")
    checkEqual(comparison.fileIncreases.map { $0.delta }, [300, 200], "file increase deltas")
    checkEqual(comparison.fileIncreases.last?.isAdded, true, "new top file marked added")
    checkEqual(comparison.fileDecreases.map { $0.path }, ["b.bin", "d.bin"],
               "file decreases ordered by delta and limited")
    checkEqual(comparison.fileDecreases.map { $0.delta }, [-300, -50], "file decrease deltas")
    checkEqual(comparison.fileDecreases.first?.modifiedAt, t2, "file delta prefers current modified time")
    checkEqual(comparison.fileDecreases.last?.modifiedAt, t1, "removed file keeps previous modified time")
    checkEqual(comparison.fileDecreases.last?.isRemoved, true, "missing top file marked removed")

    let identical = SnapshotComparator.compare(previous: previous, current: previous)
    checkEqual(identical.hasChanges, false, "identical snapshots report no changes")
    checkEqual(identical.totalDelta, 0, "identical total delta")
    check(identical.folderIncreases.isEmpty && identical.folderDecreases.isEmpty,
          "identical snapshots have no folder changes")
    check(identical.fileIncreases.isEmpty && identical.fileDecreases.isEmpty,
          "identical snapshots have no file changes")
    check(identical.categoryDeltas.allSatisfy { $0.delta == 0 }, "identical category deltas are zero")

    let otherRoot = makeSnapshot(root: "/other", total: 1_600, files: 13, dirs: 4,
                                 categories: current.categories,
                                 directories: current.directories,
                                 largestFiles: current.largestFiles, at: t2)
    let crossRoot = SnapshotComparator.compare(previous: previous, current: otherRoot)
    checkEqual(crossRoot.isSameRoot, false, "different root is flagged")
    checkEqual(crossRoot.totalDelta, 600, "different root still computes raw delta")

    let huge = makeSnapshot(root: "/data", total: UInt64.max, files: 0, dirs: 0,
                            categories: [], directories: [], largestFiles: [], at: t1)
    let zero = makeSnapshot(root: "/data", total: 0, files: 0, dirs: 0,
                            categories: [], directories: [], largestFiles: [], at: t2)
    checkEqual(SnapshotComparator.compare(previous: huge, current: zero).totalDelta, Int64.min,
               "extreme negative delta clamps without trapping")
    checkEqual(SnapshotComparator.compare(previous: zero, current: huge).totalDelta, Int64.max,
               "extreme positive delta clamps without trapping")
}

section("Snapshot store")
do {
    let directory = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("disklens-snapshot-store-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    check(SnapshotStore.defaultDirectoryURL().path.hasSuffix("Library/Application Support/DiskLens/Snapshots"),
          "default snapshot directory lives under Application Support")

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

    checkEqual(SnapshotStore.defaultRetentionLimit, 1, "default retention keeps only the last scan record")
    let defaultStore = SnapshotStore(directoryURL: directory.appendingPathComponent("last-only", isDirectory: true))
    try defaultStore.save(makeSnapshot(root: rootA, total: 10, at: base))
    try defaultStore.save(makeSnapshot(root: rootA, total: 20, at: base.addingTimeInterval(1)))
    checkEqual(defaultStore.snapshots(forRootPath: rootA).map { $0.totalAllocated }, [20],
               "default store keeps only the latest scan as the next baseline")

    let first = makeSnapshot(root: rootA, total: 100, at: base)
    let second = makeSnapshot(root: rootA, total: 200, at: base.addingTimeInterval(1))
    let third = makeSnapshot(root: rootA, total: 300, at: base.addingTimeInterval(2), tagged: true)
    try store.save(first)
    try store.save(second)
    try store.save(third)

    let listA = store.snapshots(forRootPath: rootA)
    checkEqual(listA.count, 2, "retention keeps only newest snapshots for a root")
    checkEqual(listA.map { $0.totalAllocated }, [300, 200], "snapshots newest first")
    check(listA.first == third, "snapshot JSON round trip preserves every field")
    checkEqual(listA.last, second, "retention keeps second snapshot")
    checkEqual(store.snapshots(forRootPath: rootA + "/").count, 2,
               "root lookup standardizes trailing slash")
    let storedFiles = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension.lowercased() == "json" }
    checkEqual(storedFiles.count, 2, "pruned snapshot files are deleted")

    let other = makeSnapshot(root: rootB, total: 400, at: base.addingTimeInterval(3))
    try store.save(other)
    checkEqual(store.snapshots(forRootPath: rootA).count, 2, "other root does not prune this root")
    checkEqual(store.snapshots(forRootPath: rootB).map { $0.totalAllocated }, [400],
               "other root snapshot loads independently")

    do {
        let bad = ScanSnapshot(formatVersion: 2, createdAt: base, rootPath: rootA,
                               displayName: "future", totalAllocated: 0, totalLogical: 0,
                               fileCount: 0, directoryCount: 0, skippedCount: 0,
                               categories: [], directories: [], largestFiles: [],
                               directoriesTruncated: false, filesTruncated: false)
        try store.save(bad)
        check(false, "unsupported snapshot format should throw")
    } catch SnapshotStoreError.unsupportedFormat(let version) {
        checkEqual(version, 2, "unsupported snapshot format error carries version")
    } catch {
        check(false, "unexpected snapshot store error: \(error)")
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
    checkEqual(store.snapshots(forRootPath: rootA).map { $0.totalAllocated }, [300, 200],
               "corrupt and incompatible snapshot files are ignored")

    let storedPrefix = storedFiles[0].lastPathComponent.split(separator: "-").prefix(2).joined(separator: "-") + "-"
    let prefixedCorrupt = directory.appendingPathComponent("\(storedPrefix)9999999999999-deadbeef.json")
    try Data("{broken".utf8).write(to: prefixedCorrupt)
    let prefixedFuture = directory.appendingPathComponent("\(storedPrefix)9999999999998-badf00d0.json")
    try futureData.write(to: prefixedFuture)
    checkEqual(store.snapshots(forRootPath: rootA).map { $0.totalAllocated }, [300, 200],
               "prefixed corrupt and future snapshots are ignored")
    try FileManager.default.removeItem(at: prefixedCorrupt)
    try FileManager.default.removeItem(at: prefixedFuture)

    try store.delete(second)
    checkEqual(store.snapshots(forRootPath: rootA).map { $0.totalAllocated }, [300],
               "single snapshot delete")
    try store.deleteAll(forRootPath: rootB)
    check(store.snapshots(forRootPath: rootB).isEmpty, "deleteAll clears target root")
    checkEqual(store.snapshots(forRootPath: rootA).count, 1, "deleteAll leaves other roots intact")

    let subSecondDirectory = directory.appendingPathComponent("subsecond", isDirectory: true)
    let subSecondStore = SnapshotStore(directoryURL: subSecondDirectory, retentionLimit: 5)
    let early = makeSnapshot(root: rootA, total: 2, at: base.addingTimeInterval(0.100))
    let late = makeSnapshot(root: rootA, total: 1, at: base.addingTimeInterval(0.900))
    try subSecondStore.save(late)
    try subSecondStore.save(early)
    try subSecondStore.save(makeSnapshot(root: rootA, total: 3, at: base.addingTimeInterval(0.500)))
    checkEqual(subSecondStore.snapshots(forRootPath: rootA).map { $0.totalAllocated }, [1, 3, 2],
               "millisecond timestamps preserve ordering within one second")
}

// MARK: - Scan coverage

section("Scan coverage")
do {
    let builder = SyntheticTreeBuilder(path: "/tmp/disklens-coverage")
    builder.addFile("Docs/ok.txt", size: 10)
    builder.addDirectory("Private", errorCode: UInt32(EACCES))
    builder.addDirectory("Group", errorCode: UInt32(EPERM))
    builder.addDirectory("Docs/Gone", errorCode: UInt32(ENOENT))
    builder.addDirectory("IO", errorCode: UInt32(EIO))
    builder.addDirectory("Mem", errorCode: UInt32(ENOMEM))
    builder.addDirectory("Deprecated/Legacy", errorCode: 999)
    let result = builder.result(skippedCount: 9)
    let coverage = ScanCoverage.analyze(result, sampleLimit: 3)

    checkEqual(coverage.skippedCount, 9, "coverage keeps engine skipped count")
    checkEqual(coverage.locatedCount, 6, "coverage counts error-marked locations")
    checkEqual(coverage.permissionDeniedCount, 2, "coverage classifies permission errors")
    checkEqual(coverage.notFoundCount, 1, "coverage classifies missing items")
    checkEqual(coverage.inputOutputCount, 1, "coverage classifies I/O errors")
    checkEqual(coverage.outOfMemoryCount, 1, "coverage classifies memory errors")
    checkEqual(coverage.otherCount, 1, "coverage classifies other errors")
    checkEqual(coverage.unlocatedCount, 3, "coverage computes engine-only skips")
    checkEqual(coverage.issueCount, 9, "coverage issue count is not double counted")
    checkEqual(coverage.isComplete, false, "coverage with issues is not complete")
    checkEqual(coverage.hasLocatedIssues, true, "coverage reports located issues")

    checkEqual(coverage.sampleLimit, 3, "coverage clamps sample limit")
    checkEqual(coverage.samples.map { $0.relativePath }, ["Group", "IO", "Mem"],
               "coverage samples sorted by depth then path and limited")
    checkEqual(coverage.samples.map { $0.reason }, [.permissionDenied, .inputOutput, .outOfMemory],
               "coverage sample reasons")
    checkEqual(coverage.samples.first?.errorCode, UInt32(EPERM), "coverage sample keeps error code")
    checkEqual(coverage.samples.first?.path, builder.rootURL.appendingPathComponent("Group").path,
               "coverage sample full path")
    checkEqual(coverage.samples.first?.isDirectory, true, "coverage sample item kind")

    let allSamples = ScanCoverage.analyze(result, sampleLimit: 20)
    checkEqual(allSamples.samples.count, 6, "coverage includes all located samples")
    checkEqual(allSamples.samples.last?.relativePath, "Docs/Gone", "coverage orders deeper items last")
    checkEqual(ScanCoverage.analyze(result, sampleLimit: 0).samples.count, 0,
               "zero sample limit keeps no samples")

    let complete = ScanCoverage.analyze(SyntheticTreeBuilder(path: "/tmp/disklens-coverage-ok")
        .result(displayName: "ok"))
    checkEqual(complete.isComplete, true, "clean scan is complete")
    checkEqual(complete.issueCount, 0, "clean scan has no issues")
    checkEqual(complete.locatedCount, 0, "clean scan has no located issues")
    checkEqual(complete.unlocatedCount, 0, "clean scan has no unlocated issues")
    check(complete.samples.isEmpty, "clean scan has no samples")

    let unlocatedOnly = ScanCoverage.analyze(
        SyntheticTreeBuilder(path: "/tmp/disklens-coverage-unlocated").result(skippedCount: 4))
    checkEqual(unlocatedOnly.locatedCount, 0, "unlocated-only coverage has no nodes")
    checkEqual(unlocatedOnly.unlocatedCount, 4, "unlocated-only coverage reports engine skips")
    checkEqual(unlocatedOnly.issueCount, 4, "unlocated-only issue count")
    checkEqual(unlocatedOnly.hasLocatedIssues, false, "unlocated-only has no located issues")
    checkEqual(unlocatedOnly.isComplete, false, "unlocated-only scan is incomplete")
    check(unlocatedOnly.samples.isEmpty, "unlocated-only has no sample paths")

    let mismatchBuilder = SyntheticTreeBuilder(path: "/tmp/disklens-coverage-mismatch")
    mismatchBuilder.addDirectory("Blocked", errorCode: UInt32(EACCES))
    let locatedMoreThanSkipped = ScanCoverage.analyze(mismatchBuilder.result(), sampleLimit: 5)
    checkEqual(locatedMoreThanSkipped.locatedCount, 1, "located error counted even when engine skipped 0")
    checkEqual(locatedMoreThanSkipped.unlocatedCount, 0, "unlocated never goes negative")
    checkEqual(locatedMoreThanSkipped.issueCount, 1, "issue count uses the larger of located and skipped")

    checkEqual(ScanCoverage.reason(for: UInt32(EACCES)), .permissionDenied, "EACCES reason")
    checkEqual(ScanCoverage.reason(for: UInt32(EPERM)), .permissionDenied, "EPERM reason")
    checkEqual(ScanCoverage.reason(for: UInt32(ENOENT)), .notFound, "ENOENT reason")
    checkEqual(ScanCoverage.reason(for: UInt32(EIO)), .inputOutput, "EIO reason")
    checkEqual(ScanCoverage.reason(for: UInt32(ENOMEM)), .outOfMemory, "ENOMEM reason")
    checkEqual(ScanCoverage.reason(for: 123456), .other, "unknown errno reason")
}

// MARK: - Cleanup advisor

section("Cleanup advisor")
do {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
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
    builder.addFile("Downloads/big-recent.bin", size: 160_000_000, modifiedAt: now.addingTimeInterval(-10 * 86_400))
    builder.addFile("Downloads/small-old.bin", size: 5_000, modifiedAt: oldTime)
    builder.addFile("Downloads/nested/old-nested.bin", size: 105_000_000, modifiedAt: oldTime)
    builder.addFile(".Trash/deleted.txt", size: 500)
    let result = builder.result()
    let advisor = CleanupAdvisor(homeDirectory: URL(fileURLWithPath: home, isDirectory: true))
    let suggestions = advisor.suggestions(for: result, now: now)

    checkEqual(suggestions.map { $0.id },
               ["xcode-derived-data", "xcode-device-support", "dev-tool-caches", "app-caches",
                "logs", "old-downloads", "trash"], "cleanup rule order")
    checkEqual(suggestions.map { $0.risk },
               [.safe, .safe, .safe, .review, .review, .review, .viewOnly], "cleanup risk levels")
    checkEqual(suggestions.map { $0.action },
               [.moveToTrash, .moveToTrash, .moveToTrash, .moveToTrash,
                .moveToTrash, .moveToTrash, .openTrash], "cleanup actions")
    checkEqual(suggestions.map { $0.title },
               ["Xcode DerivedData", "Xcode DeviceSupport", "开发工具缓存", "应用缓存", "日志", "旧下载", "废纸篓"],
               "cleanup rule titles")
    check(suggestions.allSatisfy { !$0.reason.isEmpty }, "every suggestion carries a reason")
    checkEqual(suggestions.reduce(UInt64(0)) { $0 + $1.totalSize }, 565_005_701, "cleanup grand total")
    for suggestion in suggestions {
        checkEqual(suggestion.totalSize, suggestion.matches.reduce(UInt64(0)) { $0 + $1.size },
                   "suggestion total equals its matches (\(suggestion.id))")
        check(suggestion.totalSize > 0 && !suggestion.matches.isEmpty, "non-empty suggestion \(suggestion.id)")
        check(suggestion.matches.allSatisfy { result.node(id: $0.nodeID) === $0.node && $0.size > 0 },
              "matches refer to live positive nodes (\(suggestion.id))")
    }
    checkEqual(suggestions[0].matches.map { $0.path }, [home + "/Library/Developer/Xcode/DerivedData"],
               "DerivedData location")
    checkEqual(suggestions[0].totalSize, 1_000, "DerivedData size")
    checkEqual(suggestions[1].matches.map { $0.name }, ["iOS DeviceSupport", "watchOS DeviceSupport"],
               "DeviceSupport merges existing paths and omits missing tvOS")
    checkEqual(suggestions[1].matches.map { $0.path },
               [home + "/Library/Developer/Xcode/iOS DeviceSupport",
                home + "/Library/Developer/Xcode/watchOS DeviceSupport"], "DeviceSupport paths")
    checkEqual(suggestions[1].totalSize, 500, "DeviceSupport total")
    check(!suggestions.flatMap { $0.matches }.contains { $0.path.contains("/macOS DeviceSupport") },
          "macOS DeviceSupport is not a rule")
    checkEqual(suggestions[2].matches.map { $0.path },
               [home + "/.npm/_cacache", home + "/Library/Caches/Homebrew",
                home + "/Library/Caches/pip", home + "/Library/Caches/CocoaPods"], "dev cache paths")
    checkEqual(suggestions[2].totalSize, 1_550, "dev cache total")
    checkEqual(suggestions[3].matches.map { $0.path }, [home + "/Library/Caches"], "app caches use literal Library/Caches")
    checkEqual(suggestions[3].totalSize, 1_850, "app cache total includes nested dev caches")
    checkEqual(suggestions[4].matches.map { $0.path }, [home + "/Library/Logs"], "logs path")
    checkEqual(suggestions[4].totalSize, 300, "logs size")
    checkEqual(suggestions[5].matches.map { $0.name },
               ["big-130.bin", "big-120.bin", "big-just-over-age.bin", "old-nested.bin", "big-100m-plus.bin"],
               "old downloads boundaries and order")
    checkEqual(suggestions[5].matches.map { $0.size },
               [130_000_000, 120_000_000, 110_000_000, 105_000_000, 100_000_001], "old download sizes")
    checkEqual(suggestions[5].totalSize, 565_000_001, "old download total")
    if let justOver = suggestions[5].matches.first(where: { $0.name == "big-just-over-age.bin" }),
       let modified = justOver.modifiedAt {
        checkClose(modified.timeIntervalSince1970,
                   now.addingTimeInterval(-(180 * 86_400 + 1)).timeIntervalSince1970,
                   accuracy: 1.0, "old download carries mtime")
    } else {
        check(false, "old download mtime missing")
    }
    checkEqual(suggestions[6].matches.map { $0.path }, [home + "/.Trash"], "trash path")
    checkEqual(suggestions[6].totalSize, 500, "trash size")
    let allMatches = suggestions.flatMap { $0.matches }
    check(!allMatches.contains { match in
        let path = match.path
        return path.contains("/Archives/") || path.contains("/Application Support/") || path.contains("/MobileSync/")
    }, "Archives, Application Support and MobileSync never match")
    let repeated = advisor.suggestions(for: result, now: now)
    checkEqual(repeated.map { $0.id }, suggestions.map { $0.id }, "cleanup deterministic rule order")
    checkEqual(repeated.flatMap { $0.nodeIDs }, suggestions.flatMap { $0.nodeIDs }, "cleanup deterministic match order")

    // Scans outside the user's home never match rule paths.
    let apps = SyntheticTreeBuilder(path: "/Applications")
    apps.addFile("Safari.app/Contents/MacOS/Safari", size: 5_000)
    apps.addFile("Utilities/Tool", size: 100)
    check(advisor.suggestions(for: apps.result(), now: now).isEmpty, "non-home scan yields no suggestions")

    // Zero-size locations and missing paths are omitted.
    let minimal = SyntheticTreeBuilder(path: "/Users/minimal")
    minimal.addFile("Library/Developer/Xcode/DerivedData/Empty/empty.o", size: 0)
    _ = minimal.addFile("Library/Caches/EmptyCache/zero", size: 0)
    check(CleanupAdvisor(homeDirectory: minimal.rootURL).suggestions(for: minimal.result(), now: now).isEmpty,
          "zero-size and missing locations are omitted")

    // Removal changes the matched locations and drops emptied rules.
    let mutable = SyntheticTreeBuilder(path: "/Users/mutable")
    mutable.addFile("Library/Developer/Xcode/DerivedData/App/Build/main.o", size: 1_000)
    mutable.addFile("Library/Developer/Xcode/iOS DeviceSupport/17.0/UIKit", size: 200)
    mutable.addFile("Library/Developer/Xcode/watchOS DeviceSupport/10.0/WatchKit", size: 300)
    mutable.addFile("Downloads/old.bin", size: 101_000_000, modifiedAt: oldTime)
    mutable.addFile(".Trash/deleted.txt", size: 500)
    let mutableResult = mutable.result()
    let mutableAdvisor = CleanupAdvisor(homeDirectory: mutable.rootURL)
    let initial = mutableAdvisor.suggestions(for: mutableResult, now: now)
    checkEqual(initial.map { $0.id }, ["xcode-derived-data", "xcode-device-support", "old-downloads", "trash"],
               "mutable fixture starts with four rules")
    let initialTotal = initial.reduce(UInt64(0)) { $0 + $1.totalSize }
    checkEqual(initialTotal, 101_002_000, "mutable fixture total")
    check(mutableResult.remove(mutableResult.node(atPath: mutable.rootURL.appendingPathComponent("Library/Developer/Xcode/DerivedData").path)!),
          "remove DerivedData")
    let afterDerived = mutableAdvisor.suggestions(for: mutableResult, now: now)
    checkEqual(afterDerived.map { $0.id }, ["xcode-device-support", "old-downloads", "trash"], "DerivedData rule disappears")
    checkEqual(afterDerived.reduce(UInt64(0)) { $0 + $1.totalSize }, initialTotal - 1_000, "total drops after DerivedData removal")
    check(mutableResult.remove(mutableResult.node(atPath: mutable.rootURL.appendingPathComponent("Library/Developer/Xcode/iOS DeviceSupport").path)!),
          "remove iOS DeviceSupport")
    let afterIOS = mutableAdvisor.suggestions(for: mutableResult, now: now)
    if let device = afterIOS.first(where: { $0.id == "xcode-device-support" }) {
        checkEqual(device.matches.map { $0.name }, ["watchOS DeviceSupport"], "merged rule keeps remaining location")
        checkEqual(device.totalSize, 300, "merged rule total recomputed")
    } else {
        check(false, "DeviceSupport rule should remain with watchOS")
    }
    check(mutableResult.remove(mutableResult.node(atPath: mutable.rootURL.appendingPathComponent("Library/Developer/Xcode/watchOS DeviceSupport").path)!),
          "remove watchOS DeviceSupport")
    check(!mutableAdvisor.suggestions(for: mutableResult, now: now).contains { $0.id == "xcode-device-support" },
          "DeviceSupport rule disappears when emptied")
    check(mutableResult.remove(mutableResult.node(atPath: mutable.rootURL.appendingPathComponent("Downloads/old.bin").path)!),
          "remove old download")
    check(!mutableAdvisor.suggestions(for: mutableResult, now: now).contains { $0.id == "old-downloads" },
          "old downloads rule disappears")
    check(mutableResult.remove(mutableResult.node(atPath: mutable.rootURL.appendingPathComponent(".Trash").path)!),
          "remove Trash")
    check(mutableAdvisor.suggestions(for: mutableResult, now: now).isEmpty, "all rules cleared after removal")

    // Old downloads keep only the 20 largest qualifying files.
    let limited = SyntheticTreeBuilder(path: "/Users/limited")
    for i in 0..<25 {
        limited.addFile("Downloads/file\(String(format: "%02d", i)).bin",
                        size: UInt64(101 + i) * 1_000_000,
                        modifiedAt: oldTime)
    }
    limited.addFile("Downloads/too-small.bin", size: 100_000_000, modifiedAt: oldTime)
    limited.addFile("Downloads/no-time.bin", size: 999_000_000, modifiedAt: nil)
    limited.addFile("Downloads/recent.bin", size: 999_000_000, modifiedAt: now.addingTimeInterval(-10 * 86_400))
    let limitedSuggestions = CleanupAdvisor(homeDirectory: limited.rootURL)
        .suggestions(for: limited.result(), now: now)
    checkEqual(limitedSuggestions.map { $0.id }, ["old-downloads"], "limited fixture only matches old downloads")
    if let old = limitedSuggestions.first {
        checkEqual(old.matches.count, 20, "old downloads capped at 20")
        checkEqual(old.matches.map { $0.name },
                   (5..<25).reversed().map { String(format: "file%02d.bin", $0) }, "20 largest old downloads in size order")
        checkEqual(old.matches.first?.size, 125_000_000, "largest old download first")
        checkEqual(old.matches.last?.size, 106_000_000, "smallest kept old download last")
        checkEqual(old.totalSize, old.matches.reduce(UInt64(0)) { $0 + $1.size }, "capped total matches")
    }
}

section("Cleanup advisor (fixture home)")
do {
    let now = Date()
    let home = try makeCleanupHome(now: now)
    defer { try? FileManager.default.removeItem(at: home) }
    guard let result = scanSync(home.path) else {
        print("  ✗ cleanup home scan failed")
        exit(1)
    }
    let advisor = CleanupAdvisor(homeDirectory: home)
    let suggestions = advisor.suggestions(for: result, now: now)
    checkEqual(suggestions.map { $0.id },
               ["xcode-derived-data", "xcode-device-support", "dev-tool-caches", "app-caches",
                "logs", "old-downloads", "trash"], "fixture home matches all seven rules")
    checkEqual(suggestions.reduce(UInt64(0)) { $0 + $1.totalSize },
               suggestions.flatMap { $0.matches }.reduce(UInt64(0)) { $0 + $1.size },
               "fixture home total matches every match")
    if let derived = suggestions.first(where: { $0.id == "xcode-derived-data" }) {
        check(derived.matches.first?.path.hasSuffix("/Library/Developer/Xcode/DerivedData") == true, "fixture DerivedData path")
        check(derived.totalSize > 0, "fixture DerivedData has size")
    } else {
        check(false, "fixture DerivedData missing")
    }
    if let device = suggestions.first(where: { $0.id == "xcode-device-support" }) {
        checkEqual(device.matches.map { $0.name }, ["iOS DeviceSupport", "watchOS DeviceSupport"], "fixture DeviceSupport merge")
    } else {
        check(false, "fixture DeviceSupport missing")
    }
    if let dev = suggestions.first(where: { $0.id == "dev-tool-caches" }) {
        checkEqual(dev.matches.map { $0.name }, ["_cacache", "Homebrew", "pip", "CocoaPods"], "fixture dev cache merge")
    } else {
        check(false, "fixture dev caches missing")
    }
    if let old = suggestions.first(where: { $0.id == "old-downloads" }) {
        checkEqual(old.matches.map { $0.name }, ["old-big.dmg"], "fixture only the large old download matches")
        check(old.matches.first?.modifiedAt != nil, "fixture old download carries modifiedAt")
    } else {
        check(false, "fixture old downloads missing")
    }
    if let trash = suggestions.first(where: { $0.id == "trash" }) {
        checkEqual(trash.action, .openTrash, "fixture Trash is view-only")
        checkEqual(trash.risk, .viewOnly, "fixture Trash risk")
    } else {
        check(false, "fixture Trash missing")
    }
    let fixtureMatches = suggestions.flatMap { $0.matches }
    check(!fixtureMatches.contains { match in
        let path = match.path
        return path.contains("/Archives/") || path.contains("/Application Support/") || path.contains("/MobileSync/")
    }, "fixture home never matches protected paths")
}

// MARK: - Cancellation & lifecycle

section("Cancellation & task lifecycle")
do {
    let busy = try makeBusyFixture()
    defer { try? FileManager.default.removeItem(at: busy) }

    // Cancel a scan that is still walking the tree; it must report .cancelled
    // promptly instead of completing as a success.
    var outcome: Result<ScanResult, ScanError>?
    let task = DiskScanTask.start(rootPath: busy.path, displayName: "busy", progress: { _ in }) { result in
        outcome = result
    }
    check(task != nil, "scan task starts before cancellation")
    task?.cancel()
    let finished = pump(until: { outcome != nil }, timeout: 20)
    check(finished, "cancelled scan completes promptly")
    if case .failure(.cancelled)? = outcome {
        // Expected: cancellation is reported as its own outcome.
    } else {
        check(false, "cancelled scan reports .cancelled")
    }

    // Releasing a task while it is still running must return immediately and
    // tear down off the calling thread; a follow-up scan keeps working.
    let releaseStart = Date()
    var orphanTask: DiskScanTask? = DiskScanTask.start(rootPath: busy.path, displayName: "orphan", progress: { _ in }) { _ in }
    orphanTask = nil
    let releaseElapsed = Date().timeIntervalSince(releaseStart)
    check(orphanTask == nil, "orphan task released")
    check(releaseElapsed < 0.5, "releasing a running task does not block (\(releaseElapsed)s)")

    let root = try makeFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let after = scanSync(root.path)
    check(after != nil, "scan still works after releasing an active task")
    checkEqual(after?.root.children.count, 6, "follow-up scan is complete")
}

// MARK: - Optional benchmarks

let arguments = CommandLine.arguments
if arguments.contains("--bench") {
    section("Benchmark: home")
    let start = Date()
    if let result = scanSync(NSHomeDirectory(), timeout: 300) {
        let elapsed = Date().timeIntervalSince(start)
        print(String(format: "  home: wall %.3fs, engine %.3fs, %@, %d files, %d dirs, %d entries, skipped %d",
                     elapsed, result.scanDuration, ByteFormat.string(result.totalAllocated),
                     result.fileCount, result.directoryCount, result.scannedEntries, result.skippedCount))
        for child in result.root.childrenSortedBySize().prefix(8) {
            print("    \(ByteFormat.string(child.size).padding(toLength: 11, withPad: " ", startingAt: 0)) \(child.name)\(child.isMountPoint ? "  [mount skipped]" : "")\(child.hasReadError ? "  [partial]" : "")")
        }
    }
}

if arguments.contains("--bench-root") {
    section("Benchmark: / (system volume scan)")
    let start = Date()
    let options = ScanOptions(skipPaths: ["/System/Volumes", "/Volumes", "/dev", "/private/var/vm"])
    if let result = scanSync("/", options: options, displayName: "Macintosh HD", timeout: 600) {
        let elapsed = Date().timeIntervalSince(start)
        print(String(format: "  root: wall %.3fs, engine %.3fs, %@, %d files, %d dirs, %d entries, skipped %d",
                     elapsed, result.scanDuration, ByteFormat.string(result.totalAllocated),
                     result.fileCount, result.directoryCount, result.scannedEntries, result.skippedCount))
        for child in result.root.childrenSortedBySize().prefix(10) {
            print("    \(ByteFormat.string(child.size).padding(toLength: 11, withPad: " ", startingAt: 0)) \(child.name)\(child.hasReadError ? "  [partial]" : "")")
        }
    }
}

print("")
if failures == 0 {
    print("✅ All \(checks) checks passed")
    exit(0)
} else {
    print("❌ \(failures) of \(checks) checks failed")
    exit(1)
}
