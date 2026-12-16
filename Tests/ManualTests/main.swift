import Foundation
import CoreGraphics
import DiskLensKit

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
checkEqual(PercentageFormat.string(0.126), "13%")
checkEqual(PercentageFormat.string(0.004), "0.40%")
checkEqual(DurationFormat.string(0.42), "0.42 秒")
checkEqual(DurationFormat.string(1.84), "1.8 秒")
checkEqual(DurationFormat.string(72), "1 分 12 秒")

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
