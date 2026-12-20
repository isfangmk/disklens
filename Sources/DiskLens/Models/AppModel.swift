import Foundation
import AppKit
import SwiftUI
import DiskLensKit

// MARK: - App model

final class AppModel: ObservableObject {
    @Published var volumes: [VolumeInfo] = []
    @Published var selectedVolumeID: String = "/" {
        didSet {
            if oldValue != selectedVolumeID {
                UserDefaults.standard.set(selectedVolumeID, forKey: Self.selectedVolumeKey)
            }
        }
    }
    @Published var route: AppRoute = .overview

    // Scan history snapshots for the current scan root (newest first).
    // Snapshots are captured, saved and rotated automatically after every
    // completed scan; there are no user-facing snapshot controls.
    @Published private(set) var snapshotHistory: [ScanSnapshot] = []
    @Published private(set) var currentSnapshot: ScanSnapshot?
    @Published private(set) var snapshotComparison: SnapshotComparison?
    @Published private(set) var isCurrentSnapshotSaved: Bool = false

    // Scanning state
    @Published var isScanning: Bool = false
    @Published var progress: ScanProgress?
    @Published var scanningDisplayName: String = ""
    @Published var scanningRootPath: String = ""

    // Scan result state
    @Published var scanResult: ScanResult?
    @Published var dataVersion: Int = 0
    @Published var selectedNodeID: Int?
    @Published var currentFolderID: Int? = 0
    @Published var viewMode: ExplorerViewMode = .treemap
    @Published var searchText: String = ""
    @Published var insightsSection: InsightsSection = .types
    @Published var insightsCategory: FileCategory?
    @Published var insightsTimeFilter: FileTimeFilter = .recent30Days

    @Published var history: [ScanHistoryEntry] = []
    @Published var quickLocations: [QuickLocation] = []
    @Published var sidebarLocations: [QuickLocation] = []
    @Published var toast: ToastMessage?
    @Published var pendingDelete: FileNode?
    @Published var isDropTargeted: Bool = false

    @Published var lastScanTargetPath: String?
    @Published var lastScanDisplayName: String?

    private var scanTask: DiskScanTask?
    private var scanGeneration: Int = 0
    private var previousRouteBeforeScan: AppRoute = .overview
    /// Keeps the process from being napped / throttled while a scan runs.
    private var scanActivity: NSObjectProtocol?
    private var toastWorkItem: DispatchWorkItem?
    private var cachedLargestFiles: (version: Int, folderID: Int, items: [FileNode])?
    private var cachedSearch: (version: Int, folderID: Int, query: String, items: [FileNode])?
    private var cachedCleanup: (version: Int, items: [CleanupSuggestion])?
    private var cachedTypeStatistics: (version: Int, stats: FileTypeStatistics)?
    private var cachedTimeFilter: (version: Int, filter: FileTimeFilter, computedAt: Date, result: FileTimeFilterResult)?
    private var cachedCoverage: (version: Int, coverage: ScanCoverage)?
    private let cleanupAdvisor = CleanupAdvisor()
    private let snapshotStore: SnapshotStore
    private var activeScanIsVolume: Bool = false

    /// Automation options parsed from the environment at launch.
    private let launchOptions: LaunchOptions
    private var launchOverridesPending: Bool
    private var launchRouteOverridePending: Bool

    private static let selectedVolumeKey = "disklens.selectedVolume.v1"
    private static let historyKey = "disklens.scanHistory.v1"
    private static let snapshotDisplayFolderLimit = 5
    private static let snapshotDisplayFileLimit = 5

    init() {
        let options = LaunchOptions.fromEnvironment()
        self.launchOptions = options
        self.launchOverridesPending = options.hasResultOverrides
        self.launchRouteOverridePending = options.initialRoute != nil
        self.snapshotStore = SnapshotStore(directoryURL: SnapshotStore.defaultDirectoryURL())
        // Create the app-support folder before the first scan so its parent
        // directories are never counted as new after the first snapshot save.
        try? FileManager.default.createDirectory(at: snapshotStore.directoryURL,
                                                 withIntermediateDirectories: true)

        volumes = Self.loadVolumes()
        quickLocations = QuickLocation.catalog()
        sidebarLocations = QuickLocation.sidebarCatalog()
        history = Self.loadHistory()

        let savedVolume = UserDefaults.standard.string(forKey: Self.selectedVolumeKey) ?? "/"
        if volumes.contains(where: { $0.id == savedVolume }) {
            selectedVolumeID = savedVolume
        } else {
            selectedVolumeID = volumes.first?.id ?? "/"
        }

        DispatchQueue.main.async { [weak self] in
            self?.applyLaunchEnvironment()
        }
    }

    // MARK: Volumes

    private static func loadVolumes() -> [VolumeInfo] {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeIsLocalKey, .volumeIsInternalKey, .volumeIsBrowsableKey
        ]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
        var result: [VolumeInfo] = []
        var seen = Set<String>()

        for url in urls {
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            let standardized = url.standardizedFileURL
            let path = standardized.path
            let isLocal = values.volumeIsLocal ?? false
            guard isLocal, path == "/" || path.hasPrefix("/Volumes/") else { continue }
            guard let totalValue = values.volumeTotalCapacity, totalValue > 0 else { continue }
            let total = UInt64(totalValue)
            let availableRaw = values.volumeAvailableCapacity ?? 0
            let available = UInt64(max(0, min(Int64(availableRaw), Int64(totalValue))))
            let name = values.volumeName ?? (path == "/" ? "Macintosh HD" : standardized.lastPathComponent)
            let isInternal = values.volumeIsInternal ?? (path == "/")
            let info = VolumeInfo(id: path,
                                  name: name,
                                  url: standardized,
                                  total: total,
                                  available: available,
                                  isInternal: isInternal,
                                  isLocal: isLocal,
                                  fileSystem: filesystemType(at: path))
            result.append(info)
            seen.insert(path)
        }

        if !seen.contains("/") {
            result.insert(VolumeInfo(id: "/", name: "Macintosh HD", url: URL(fileURLWithPath: "/", isDirectory: true),
                                     total: 0, available: 0, isInternal: true, isLocal: true, fileSystem: "APFS"), at: 0)
        }
        result.sort { lhs, rhs in
            if lhs.isRoot != rhs.isRoot { return lhs.isRoot }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return result
    }

    private static func filesystemType(at path: String) -> String {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return "磁盘" }
        let raw = withUnsafePointer(to: &info.f_fstypename) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: 16) { cString in
                String(cString: cString)
            }
        }
        switch raw.lowercased() {
        case "apfs": return "APFS"
        case "hfs": return "HFS+"
        case "exfat": return "exFAT"
        case "msdos": return "FAT32"
        case "ntfs": return "NTFS"
        case "nfs": return "NFS"
        case "smbfs": return "SMB"
        case "ufs": return "UFS"
        default: return raw.isEmpty ? "磁盘" : raw.uppercased()
        }
    }

    var selectedVolume: VolumeInfo? {
        volumes.first(where: { $0.id == selectedVolumeID }) ?? volumes.first
    }

    func selectVolume(_ volume: VolumeInfo) {
        selectedVolumeID = volume.id
        if route == .analyze || route == .insights || route == .cleanup || route == .changes {
            // Show the overview for the newly picked volume. The previous scan
            // stays available from the sidebar.
            withAnimation(.easeInOut(duration: 0.22)) {
                route = .overview
            }
        }
    }

    private func volumeContaining(_ path: String) -> VolumeInfo? {
        volumes
            .filter { volume in
                if volume.id == "/" { return path.hasPrefix("/") }
                return path == volume.id || path.hasPrefix(volume.id + "/")
            }
            .max(by: { $0.id.count < $1.id.count })
    }

    // MARK: History persistence

    private static func loadHistory() -> [ScanHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: historyKey) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ScanHistoryEntry].self, from: data)) ?? []
    }

    private func saveHistory() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(history) {
            UserDefaults.standard.set(data, forKey: Self.historyKey)
        }
    }

    private func recordHistory(for result: ScanResult) {
        let entry = ScanHistoryEntry(id: UUID(),
                                     path: result.rootURL.path,
                                     displayName: result.displayName,
                                     allocatedBytes: result.totalAllocated,
                                     fileCount: result.fileCount,
                                     date: Date(),
                                     duration: result.scanDuration,
                                     isVolume: result.volumePath != nil)
        history.removeAll { $0.path == entry.path }
        history.insert(entry, at: 0)
        if history.count > 6 { history = Array(history.prefix(6)) }
        saveHistory()
    }

    // MARK: Scanning

    func scanSelectedVolume() {
        guard let volume = selectedVolume else { return }
        startScan(url: volume.url, displayName: volume.name, asVolume: true)
    }

    func scanPrimary() {
        if route == .analyze, let result = scanResult {
            startScan(url: result.rootURL, displayName: result.displayName)
        } else {
            scanSelectedVolume()
        }
    }

    func startScan(url: URL, displayName: String? = nil, asVolume: Bool? = nil,
                   returnToRoute: AppRoute? = nil) {
        let standardized = url.standardizedFileURL
        let path = standardized.path
        guard FileManager.default.fileExists(atPath: path) else {
            showToast("找不到这个位置", symbol: "exclamationmark.triangle.fill", style: .error)
            return
        }

        scanGeneration += 1
        let generation = scanGeneration
        scanTask?.cancel()

        let volume = volumes.first(where: { $0.id == path })
        let name = displayName ?? inferDisplayName(for: standardized)
        let isVolumeTarget = asVolume ?? (volume != nil)
        activeScanIsVolume = isVolumeTarget

        previousRouteBeforeScan = route
        scanningDisplayName = name
        scanningRootPath = path
        progress = nil
        isScanning = true
        beginScanActivity()
        searchText = ""
        lastScanTargetPath = path
        lastScanDisplayName = name

        var options = ScanOptions()
        if path == "/" {
            options.skipPaths = ["/System/Volumes", "/Volumes", "/dev", "/private/var/vm"]
        }
        if let snapshotSkip = ownSnapshotSkipPath(forRoot: path),
           !options.skipPaths.contains(snapshotSkip) {
            options.skipPaths.append(snapshotSkip)
        }

        let task = DiskScanTask.start(rootPath: path,
                                      displayName: name,
                                      options: options,
                                      progress: { [weak self] incoming in
            guard let self, self.scanGeneration == generation else { return }
            self.progress = incoming
        }, completion: { [weak self] result in
            guard let self, self.scanGeneration == generation else { return }
            self.finishScan(result: result,
                            targetURL: standardized,
                            displayName: name,
                            isVolumeTarget: isVolumeTarget,
                            previousRoute: previousRouteBeforeScan,
                            returnToRoute: returnToRoute)
        })
        scanTask = task
        withAnimation(.easeInOut(duration: 0.22)) {
            route = .analyze
        }
    }

    /// DiskLens's own app-support folder (`.../Application Support/DiskLens`,
    /// which holds the snapshots) is app metadata, not user data. Skipping it
    /// whenever it lies strictly inside the scanned root keeps snapshot JSON
    /// files and their parent folders out of totals, counts, largest-file
    /// lists and comparisons, so a plain rescan never reports its own saved
    /// snapshot as new data. Scanning that folder itself as the root is still
    /// allowed.
    private func ownSnapshotSkipPath(forRoot rootPath: String) -> String? {
        let rootURL = URL(fileURLWithPath: rootPath).standardizedFileURL
        let supportURL = snapshotStore.directoryURL.deletingLastPathComponent().standardizedFileURL
        let roots = Set([rootURL.path, rootURL.resolvingSymlinksInPath().path])
        let supportPaths = Set([supportURL.path, supportURL.resolvingSymlinksInPath().path])
        for root in roots {
            for support in supportPaths where support != root {
                if root == "/" || support.hasPrefix(root + "/") {
                    return supportURL.resolvingSymlinksInPath().path
                }
            }
        }
        return nil
    }

    private func finishScan(result: Result<ScanResult, ScanError>,
                            targetURL: URL,
                            displayName: String,
                            isVolumeTarget: Bool,
                            previousRoute: AppRoute,
                            returnToRoute: AppRoute?) {
        scanTask = nil
        isScanning = false
        endScanActivity()
        progress = nil
        switch result {
        case .success(let scan):
            scanResult = scan
            dataVersion += 1
            cachedLargestFiles = nil
            cachedSearch = nil
            cachedCleanup = nil
            cachedTypeStatistics = nil
            cachedTimeFilter = nil
            cachedCoverage = nil
            selectedNodeID = nil
            currentFolderID = scan.root.id
            searchText = ""
            viewMode = .treemap
            recordHistory(for: scan)
            prepareSnapshots(for: scan)

            if let volumePath = scan.volumePath, volumes.contains(where: { $0.id == volumePath }) {
                selectedVolumeID = volumePath
            } else if let containing = volumeContaining(scan.rootURL.path) {
                selectedVolumeID = containing.id
            }
            applyLaunchOverrides(to: scan)
            if let launchRoute = consumeLaunchRouteOverride() {
                // Launch automation opens its page immediately so screenshots
                // and checks do not depend on a transition animation.
                route = launchRoute
            } else if let returnToRoute {
                // Rescanning from a tool page keeps the user there instead of
                // bouncing through Space Analysis.
                withAnimation(.easeInOut(duration: 0.25)) {
                    route = returnToRoute
                }
            } else {
                withAnimation(.easeInOut(duration: 0.25)) {
                    route = .analyze
                }
            }
        case .failure(.cancelled):
            withAnimation(.easeInOut(duration: 0.22)) {
                route = (previousRoute == .analyze && scanResult == nil) ? .overview : previousRoute
            }
        case .failure(let error):
            withAnimation(.easeInOut(duration: 0.22)) {
                route = previousRoute
            }
            showToast(error.localizedDescription, symbol: "exclamationmark.triangle.fill", style: .error)
        }
    }

    func cancelScan() {
        scanTask?.cancel()
    }

    /// Marks the process as performing user-visible work so App Nap / display
    /// sleep does not throttle the scan threads.
    private func beginScanActivity() {
        guard scanActivity == nil else { return }
        scanActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled, .idleDisplaySleepDisabled],
            reason: "DiskLens 正在扫描磁盘"
        )
    }

    private func endScanActivity() {
        if let scanActivity {
            ProcessInfo.processInfo.endActivity(scanActivity)
            self.scanActivity = nil
        }
    }

    func rescan() {
        // Rescanning from a tool page returns to that page once the fresh
        // result is ready; other entry points keep landing on analysis.
        let returnRoute: AppRoute?
        switch route {
        case .insights, .changes, .cleanup: returnRoute = route
        case .overview, .analyze: returnRoute = nil
        }
        if let result = scanResult {
            startScan(url: result.rootURL, displayName: result.displayName,
                      returnToRoute: returnRoute)
        } else if let path = lastScanTargetPath {
            startScan(url: URL(fileURLWithPath: path), displayName: lastScanDisplayName,
                      returnToRoute: returnRoute)
        } else {
            scanSelectedVolume()
        }
    }

    func rescanHistory(_ entry: ScanHistoryEntry) {
        startScan(url: URL(fileURLWithPath: entry.path), displayName: entry.displayName)
    }

    func scanQuickLocation(_ location: QuickLocation) {
        startScan(url: location.url, displayName: location.title)
    }

    func openFolderPicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = false
        panel.prompt = "开始分析"
        panel.message = "选择要分析的文件夹"
        panel.directoryURL = scanResult?.rootURL ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url {
            startScan(url: url)
        }
    }

    func handleDroppedURL(_ url: URL) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            showToast("请拖入一个文件夹", symbol: "folder.badge.questionmark", style: .info)
            return
        }
        startScan(url: url)
    }

    private func inferDisplayName(for url: URL) -> String {
        let path = url.standardizedFileURL.path
        if let volume = volumes.first(where: { $0.id == path }) { return volume.name }
        if let quick = (quickLocations + sidebarLocations).first(where: { $0.path == path }) { return quick.title }
        if path == NSHomeDirectory() { return "个人目录" }
        if path == "/" { return "Macintosh HD" }
        let last = url.lastPathComponent
        return last.isEmpty ? "磁盘" : last
    }

    // MARK: Scan result navigation

    var currentFolder: FileNode? {
        guard let result = scanResult else { return nil }
        return result.node(id: currentFolderID ?? result.root.id) ?? result.root
    }

    var selectedNode: FileNode? {
        guard let result = scanResult, let id = selectedNodeID else { return nil }
        return result.node(id: id)
    }

    var inspectorNode: FileNode? {
        selectedNode ?? currentFolder
    }

    var breadcrumbNodes: [FileNode] {
        guard let folder = currentFolder else { return [] }
        var nodes: [FileNode] = [folder]
        var cursor = folder
        while let parent = cursor.parent {
            nodes.append(parent)
            cursor = parent
        }
        return nodes.reversed()
    }

    func select(nodeID: Int?) {
        guard let id = nodeID, let node = scanResult?.node(id: id) else {
            selectedNodeID = nil
            return
        }
        selectedNodeID = node.id
    }

    func select(_ node: FileNode?) {
        if let node, !node.isRemoved {
            selectedNodeID = node.id
        } else {
            selectedNodeID = nil
        }
    }

    func clearSelection() {
        selectedNodeID = nil
    }

    func openFolder(_ node: FileNode) {
        guard node.isDirectory, let live = scanResult?.node(id: node.id), !live.isRemoved else { return }
        currentFolderID = live.id
        selectedNodeID = nil
    }

    func goUp() {
        guard let folder = currentFolder, let parent = folder.parent else { return }
        currentFolderID = parent.id
        selectedNodeID = nil
    }

    func navigateToAncestor(_ node: FileNode) {
        guard let live = scanResult?.node(id: node.id) else { return }
        currentFolderID = live.id
        selectedNodeID = nil
    }

    func openSearchResult(_ node: FileNode) {
        guard let live = scanResult?.node(id: node.id), !live.isRemoved else { return }
        searchText = ""
        if live.isDirectory {
            currentFolderID = live.id
            selectedNodeID = nil
        } else {
            currentFolderID = live.parent?.id ?? scanResult?.root.id ?? 0
            selectedNodeID = live.id
        }
    }

    /// Jumps from an insight row to the file in the list view of its parent
    /// folder, selecting it and scrolling it into view.
    func locate(_ node: FileNode) {
        guard let live = scanResult?.node(id: node.id), !live.isRemoved else { return }
        openSearchResult(live)
        withAnimation(.easeInOut(duration: 0.22)) {
            viewMode = .list
            route = .analyze
        }
    }

    /// Search hits for the current query inside `folder` (the folder shown in
    /// the breadcrumb; `nil` falls back to the scan root). SwiftUI re-evaluates
    /// view bodies often (hover, selection, window resize), so the subtree
    /// search is cached per data version, folder and query.
    func searchResults(in folder: FileNode?) -> [FileNode] {
        guard let result = scanResult else { return [] }
        let target = folder ?? result.root
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cached = cachedSearch, cached.version == dataVersion,
           cached.folderID == target.id, cached.query == query {
            return cached.items
        }
        let items = result.search(query, in: target, limit: 120)
        cachedSearch = (dataVersion, target.id, query, items)
        return items
    }

    /// Largest files in the whole scan (used by the overview insights).
    func largestFiles() -> [FileNode] {
        largestFiles(in: scanResult?.root)
    }

    /// Largest files inside `folder` (the folder currently shown in the
    /// breadcrumb). Passing `nil` falls back to the scan root.
    func largestFiles(in folder: FileNode?, limit: Int = 100) -> [FileNode] {
        guard let result = scanResult else { return [] }
        let target = folder ?? result.root
        if let cached = cachedLargestFiles, cached.version == dataVersion, cached.folderID == target.id {
            return cached.items
        }
        let items = result.largestFiles(in: target, limit: limit)
        cachedLargestFiles = (dataVersion, target.id, items)
        return items
    }

    // MARK: File insights

    /// Category shares and largest items for the current scan. Cached per
    /// `dataVersion` because the sidebar badge, top bar and page all read it.
    func fileTypeStatistics() -> FileTypeStatistics {
        guard let result = scanResult else { return .empty }
        if let cached = cachedTypeStatistics, cached.version == dataVersion {
            return cached.stats
        }
        let stats = FileTypeAnalyzer.statistics(for: result)
        cachedTypeStatistics = (dataVersion, stats)
        return stats
    }

    /// Files matching a modification-time preset. The scan walks the node
    /// table once, so the result is cached per `dataVersion` and filter for a
    /// short while (the time windows are day-scale, but "now" still moves).
    func fileTimeFilterResult(_ filter: FileTimeFilter) -> FileTimeFilterResult {
        guard let result = scanResult else {
            return FileTimeFilterResult(filter: filter, files: [], totalBytes: 0, totalCount: 0)
        }
        let now = Date()
        if let cached = cachedTimeFilter, cached.version == dataVersion, cached.filter == filter {
            let age = now.timeIntervalSince(cached.computedAt)
            if age >= 0 && age < 300 {
                return cached.result
            }
        }
        let filtered = FileTimeQuery.files(filter, in: result, now: now)
        cachedTimeFilter = (dataVersion, filter, now, filtered)
        return filtered
    }

    // MARK: Cleanup advisor

    /// Cleanup suggestions for the current scan. Rules only inspect nodes in
    /// `scanResult`, and results are cached per `dataVersion` so the sidebar
    /// badge, page and removal updates all share one pass.
    func cleanupSuggestions() -> [CleanupSuggestion] {
        guard let result = scanResult else { return [] }
        if let cached = cachedCleanup, cached.version == dataVersion {
            return cached.items
        }
        let items = cleanupAdvisor.suggestions(for: result)
        cachedCleanup = (dataVersion, items)
        return items
    }

    var cleanupTotalSize: UInt64 {
        cleanupSuggestions().reduce(UInt64(0)) { $0 + $1.totalSize }
    }

    func openTrash() {
        let trash = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(".Trash", isDirectory: true)
        if !NSWorkspace.shared.open(trash) {
            showToast("无法打开废纸篓", symbol: "trash.fill", style: .error)
        }
    }

    // MARK: Quick location helpers

    func size(for location: QuickLocation) -> UInt64? {
        scanResult?.node(atPath: location.path)?.size
    }

    func historyEntry(for location: QuickLocation) -> ScanHistoryEntry? {
        history.first { $0.path == location.path }
    }

    // MARK: Hero slices

    func heroSlices(for volume: VolumeInfo) -> [HeroSlice] {
        let free = volume.available
        let used = volume.used
        let total = max(volume.total, 1)

        if let result = scanResult, result.volumePath == volume.id, result.totalAllocated > 0 {
            let children = result.root.childrenSortedBySize().filter { $0.size > 0 && !$0.isRemoved }
            let maxSlices = 5
            var slices: [HeroSlice] = []
            var consumed: UInt64 = 0
            if children.count > maxSlices {
                for (index, child) in children.prefix(maxSlices - 1).enumerated() {
                    slices.append(HeroSlice(id: "cat-\(child.id)", name: child.name, bytes: child.size,
                                            rgb: Theme.category(index), isFree: false, isOther: false, nodeID: child.id))
                    consumed += child.size
                }
                let tail = children.dropFirst(maxSlices - 1)
                let tailBytes = tail.reduce(UInt64(0)) { $0 + $1.size }
                if tailBytes > 0 {
                    slices.append(HeroSlice(id: "aggregate", name: "其他 \(tail.count) 项", bytes: tailBytes,
                                            rgb: Theme.aggregateColorLight, isFree: false, isOther: true, nodeID: nil))
                    consumed += tailBytes
                }
            } else {
                for (index, child) in children.enumerated() {
                    slices.append(HeroSlice(id: "cat-\(child.id)", name: child.name, bytes: child.size,
                                            rgb: Theme.category(index), isFree: false, isOther: false, nodeID: child.id))
                    consumed += child.size
                }
            }
            let scanned = result.totalAllocated
            if used > scanned {
                let other = used - scanned
                slices.append(HeroSlice(id: "system", name: "系统及其他", bytes: other,
                                        rgb: RGBColor(0x64748B), isFree: false, isOther: true, nodeID: nil))
                consumed += other
            }
            if free > 0 {
                slices.append(HeroSlice(id: "free", name: "可用空间", bytes: free,
                                        rgb: RGBColor(0x94A3B8), isFree: true, isOther: false, nodeID: nil))
                consumed += free
            }
            if consumed < total {
                slices.append(HeroSlice(id: "rest", name: "其他", bytes: total - consumed,
                                        rgb: RGBColor(0x64748B), isFree: false, isOther: true, nodeID: nil))
            }
            return slices
        }

        var slices: [HeroSlice] = []
        if used > 0 {
            slices.append(HeroSlice(id: "used", name: "已用空间", bytes: used, rgb: RGBColor(0x6FF2CB), isFree: false, isOther: false, nodeID: nil))
        }
        if free > 0 {
            slices.append(HeroSlice(id: "free", name: "可用空间", bytes: free, rgb: RGBColor(0x94A3B8), isFree: true, isOther: false, nodeID: nil))
        }
        return slices
    }

    // MARK: File actions

    func revealInFinder(_ node: FileNode) {
        NSWorkspace.shared.activateFileViewerSelecting([node.url])
    }

    func copyPath(_ node: FileNode) {
        copyText(node.fullPath)
    }

    func copyText(_ text: String, toast message: String = "路径已复制到剪贴板") {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        if !message.isEmpty {
            showToast(message, symbol: "doc.on.doc.fill", style: .success)
        }
    }

    // MARK: Scan coverage

    /// Coverage summary for the current scan: error-marked nodes plus the
    /// engine's skipped count. Cached per `dataVersion`.
    func scanCoverage() -> ScanCoverage {
        guard let result = scanResult else { return .complete }
        if let cached = cachedCoverage, cached.version == dataVersion {
            return cached.coverage
        }
        let coverage = ScanCoverage.analyze(result)
        cachedCoverage = (dataVersion, coverage)
        return coverage
    }

    func openFullDiskAccessSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else {
            return
        }
        if !NSWorkspace.shared.open(url) {
            showToast("无法打开系统设置，请手动前往「隐私与安全性 → 完全磁盘访问权限」",
                      symbol: "gearshape.fill", style: .info)
        }
    }

    // MARK: Scan snapshots

    private func mergeCurrentSnapshotIntoHistory() {
        guard let current = currentSnapshot else { return }
        var combined = snapshotHistory.filter { $0.id != current.id }
        combined.append(current)
        combined.sort { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        snapshotHistory = Array(combined.prefix(snapshotStore.retentionLimit))
    }

    /// Captures the current scan and persists it automatically. A previous
    /// snapshot for the same root becomes the comparison baseline; older
    /// snapshots beyond the store's retention limit are pruned by `save`.
    private func prepareSnapshots(for scan: ScanResult) {
        let current = ScanSnapshot.capture(from: scan)
        currentSnapshot = current
        snapshotHistory = snapshotStore.snapshots(forRootPath: current.rootPath)
        do {
            try snapshotStore.save(current)
            isCurrentSnapshotSaved = true
            mergeCurrentSnapshotIntoHistory()
        } catch {
            isCurrentSnapshotSaved = false
            showToast("无法保存本次快照：\(error.localizedDescription)",
                      symbol: "exclamationmark.triangle.fill", style: .error)
        }
        refreshSnapshotComparison()
    }

    private func refreshSnapshotComparison() {
        guard let current = currentSnapshot else {
            snapshotComparison = nil
            return
        }
        let previous: ScanSnapshot?
        if isCurrentSnapshotSaved {
            previous = snapshotHistory.first(where: { $0.id != current.id })
        } else {
            previous = snapshotHistory.first
        }
        snapshotComparison = previous.map {
            SnapshotComparator.compare(previous: $0, current: current,
                                       folderLimit: Self.snapshotDisplayFolderLimit,
                                       fileLimit: Self.snapshotDisplayFileLimit)
        }
    }

    func requestDelete(_ node: FileNode) {
        guard !node.isRoot else {
            showToast("无法移除扫描根目录", symbol: "exclamationmark.triangle.fill", style: .error)
            return
        }
        pendingDelete = node
    }

    /// Moves the pending item to the Trash after the user confirmed the alert.
    /// The scan result the item came from is captured now: recycling is
    /// asynchronous, and the user may finish or start another scan meanwhile.
    func confirmDelete() {
        guard let node = pendingDelete else { return }
        pendingDelete = nil
        guard let result = scanResult, let live = result.node(id: node.id), live === node, !live.isRoot else {
            return
        }
        let url = live.url
        NSWorkspace.shared.recycle([url]) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.showToast("无法移到废纸篓：\(error.localizedDescription)", symbol: "exclamationmark.triangle.fill", style: .error)
                } else {
                    self.finishRemoval(of: live, from: result)
                }
            }
        }
    }

    private func finishRemoval(of node: FileNode, from result: ScanResult) {
        let removedSize = node.size
        let toastText = "已移到废纸篓 · 释放 \(ByteFormat.string(removedSize))"

        // The item is gone from disk either way. If the analysis has been
        // replaced while the recycle request was in flight, the old result is
        // discarded with it and there is nothing to update in the UI.
        guard scanResult === result else {
            showToast(toastText, symbol: "trash.fill", style: .success)
            return
        }

        let current = currentFolder
        let selected = selectedNode
        let fallbackParentID = node.parent?.id ?? result.root.id
        let currentAffected = Self.isDescendant(current, of: node)
        let selectionAffected = Self.isDescendant(selected, of: node)
        guard result.remove(node) else { return }

        if currentAffected {
            currentFolderID = result.node(id: fallbackParentID) != nil ? fallbackParentID : result.root.id
        } else if result.node(id: currentFolderID ?? result.root.id) == nil {
            currentFolderID = result.root.id
        }
        if selectionAffected {
            selectedNodeID = nil
        } else if let selectedID = selectedNodeID, result.node(id: selectedID) == nil {
            selectedNodeID = nil
        }
        dataVersion += 1
        cachedLargestFiles = nil
        cachedSearch = nil
        cachedCleanup = nil
        cachedTypeStatistics = nil
        cachedTimeFilter = nil
        cachedCoverage = nil
        showToast(toastText, symbol: "trash.fill", style: .success)
    }

    private static func isDescendant(_ candidate: FileNode?, of ancestor: FileNode) -> Bool {
        var cursor = candidate
        while let current = cursor {
            if current === ancestor { return true }
            cursor = current.parent
        }
        return false
    }

    // MARK: Toast

    func showToast(_ text: String, symbol: String = "checkmark.circle.fill", style: ToastStyle = .info) {
        toastWorkItem?.cancel()
        let item = ToastMessage(text: text, symbol: symbol, style: style)
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            toast = item
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.toast?.id == item.id {
                withAnimation(.easeOut(duration: 0.22)) {
                    self.toast = nil
                }
            }
        }
        toastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8, execute: work)
    }

    // MARK: Launch automation

    private func applyLaunchEnvironment() {
        guard case let .path(rawPath, nameOverride, volumeOverride)? = launchOptions.autoscan else { return }
        let expanded = (rawPath as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        let asVolume = volumeOverride ?? volumes.contains(where: { $0.id == url.path })
        let name = nameOverride ?? inferDisplayName(for: url)
        startScan(url: url, displayName: name, asVolume: asVolume)
    }

    /// One-shot application of `DISKLENS_VIEW`, `DISKLENS_FOLDER`,
    /// `DISKLENS_FOCUS` and `DISKLENS_SEARCH` after the first scan completes.
    private func applyLaunchOverrides(to scan: ScanResult) {
        guard launchOverridesPending else { return }
        launchOverridesPending = false
        if let mode = launchOptions.viewMode {
            viewMode = mode
        }
        if let folderPath = launchOptions.folderPath,
           let folder = resolve(path: folderPath, in: scan), folder.isDirectory {
            currentFolderID = folder.id
        }
        if let focusPath = launchOptions.focusPath,
           let node = resolve(path: focusPath, in: scan) {
            selectedNodeID = node.id
        }
        if let search = launchOptions.searchText {
            searchText = search
        }
        if let section = launchOptions.insightsSection {
            insightsSection = section
        }
        if let category = launchOptions.insightsCategory {
            insightsCategory = category
        }
        if let filter = launchOptions.insightsFilter {
            insightsTimeFilter = filter
        }
    }

    private func consumeLaunchRouteOverride() -> AppRoute? {
        guard launchRouteOverridePending else { return nil }
        launchRouteOverridePending = false
        return launchOptions.initialRoute
    }

    /// Resolves an absolute path or a path relative to the scan root.
    private func resolve(path value: String, in scan: ScanResult) -> FileNode? {
        if value.hasPrefix("/") {
            return scan.node(atPath: value)
        }
        let url = scan.rootURL.appendingPathComponent(value)
        return scan.node(atPath: url.path)
    }
}
