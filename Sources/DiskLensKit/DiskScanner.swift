import Foundation
import CDiskScanner

public struct ScanOptions {
    /// 0 lets the C engine pick min(8, CPU count), clamped to at least 2.
    public var threadCount: UInt32
    /// Follow directories that reside on another device (e.g. network mounts).
    public var crossFilesystems: Bool
    /// Absolute paths whose subtrees are ignored entirely.
    public var skipPaths: [String]

    public init(threadCount: UInt32 = 0,
                crossFilesystems: Bool = false,
                skipPaths: [String] = []) {
        self.threadCount = threadCount
        self.crossFilesystems = crossFilesystems
        self.skipPaths = skipPaths
    }
}

public struct ScanProgress {
    public let filesSeen: UInt64
    public let dirsSeen: UInt64
    public let logicalBytes: UInt64
    public let allocatedBytes: UInt64
    public let skipped: UInt64
    public let elapsed: TimeInterval
    public let currentPath: String
    public let isFinished: Bool
    public let isCancelled: Bool
}

public enum ScanError: Error, LocalizedError {
    case startFailed(path: String)
    case cancelled
    case resultUnavailable

    public var errorDescription: String? {
        switch self {
        case .startFailed(let path):
            return "无法开始扫描：\(path)"
        case .cancelled:
            return "扫描已取消"
        case .resultUnavailable:
            return "扫描完成，但无法读取结果"
        }
    }
}

/// Owns one native scan. The heavy lifting happens in `CDiskScanner`; this
/// wrapper turns its flat node table into `FileNode` objects off the main thread.
public final class DiskScanTask {
    public typealias ProgressHandler = (ScanProgress) -> Void
    public typealias CompletionHandler = (Result<ScanResult, ScanError>) -> Void

    private var handle: OpaquePointer?
    private var timer: DispatchSourceTimer?
    private let lock = NSLock()
    private let pollQueue = DispatchQueue(label: "com.disklens.scanner.poll", qos: .userInitiated)
    private var finished = false

    private let rootURL: URL
    private let displayName: String
    private let rootPath: String
    private let startedAt: Date
    private let progressHandler: ProgressHandler
    private let completionHandler: CompletionHandler

    public static func start(rootPath: String,
                             displayName: String,
                             options: ScanOptions = ScanOptions(),
                             progress: @escaping ProgressHandler,
                             completion: @escaping CompletionHandler) -> DiskScanTask? {
        let standardized = URL(fileURLWithPath: rootPath).standardizedFileURL
        var flags: UInt32 = UInt32(DL_SCAN_DEFAULT)
        if options.crossFilesystems {
            flags |= UInt32(DL_SCAN_CROSS_FILESYSTEMS)
        }

        let cSkipPaths: [UnsafeMutablePointer<CChar>?] = options.skipPaths.map { strdup($0) }
        let skipPointers: [UnsafePointer<CChar>?] = cSkipPaths.map { $0.map { UnsafePointer($0) } }
        let handle: OpaquePointer? = standardized.path.withCString { cPath in
            skipPointers.withUnsafeBufferPointer { buffer in
                dl_scan_start(cPath, options.threadCount, flags, buffer.baseAddress, buffer.count)
            }
        }
        for pointer in cSkipPaths { free(pointer) }

        guard let handle else {
            DispatchQueue.main.async {
                completion(.failure(.startFailed(path: rootPath)))
            }
            return nil
        }

        let task = DiskScanTask(handle: handle,
                                rootURL: standardized,
                                displayName: displayName,
                                progress: progress,
                                completion: completion)
        task.begin()
        return task
    }

    private init(handle: OpaquePointer,
                 rootURL: URL,
                 displayName: String,
                 progress: @escaping ProgressHandler,
                 completion: @escaping CompletionHandler) {
        self.handle = handle
        self.rootURL = rootURL
        self.displayName = displayName
        self.rootPath = rootURL.path
        self.startedAt = Date()
        self.progressHandler = progress
        self.completionHandler = completion
    }

    private func begin() {
        let source = DispatchSource.makeTimerSource(queue: pollQueue)
        source.schedule(deadline: .now() + .milliseconds(70),
                        repeating: .milliseconds(80),
                        leeway: .milliseconds(12))
        source.setEventHandler { [weak self] in
            self?.tick()
        }
        lock.lock()
        timer = source
        lock.unlock()
        source.resume()
    }

    public func cancel() {
        lock.lock()
        if let handle, !finished {
            dl_scan_cancel(handle)
        }
        lock.unlock()
    }

    /// Cancelled scans are joined on this queue instead of the releasing
    /// thread: `dl_scan_free` waits for every worker, and a worker may be
    /// blocked in a slow file-system call. Releasing a task (for example on the
    /// main thread when a new scan replaces it) must never wait for that.
    private static let reapQueue = DispatchQueue(label: "com.disklens.scanner.reap", qos: .utility)

    deinit {
        timer?.cancel()
        lock.lock()
        let orphan = handle
        handle = nil
        finished = true
        lock.unlock()

        if let orphan {
            dl_scan_cancel(orphan)
            Self.reapQueue.async {
                dl_scan_free(orphan)
            }
        }
    }

    private func tick() {
        lock.lock()
        guard let handle, !finished else {
            lock.unlock()
            return
        }

        var cProgress = DLScanProgress()
        let done = dl_scan_poll(handle, &cProgress) != 0
        if !done {
            lock.unlock()
            let progress = makeProgress(from: cProgress)
            DispatchQueue.main.async { [weak self] in
                self?.progressHandler(progress)
            }
            return
        }

        // The scan is over (finished or cancelled). Detach the native handle
        // before doing any heavy work so cancel() from another thread never
        // waits on result construction or worker teardown.
        let cancelled = cProgress.cancelled != 0
        finished = true
        self.handle = nil
        timer?.cancel()
        timer = nil
        lock.unlock()

        if cancelled {
            dl_scan_free(handle)
            DispatchQueue.main.async { [weak self] in
                self?.completionHandler(.failure(.cancelled))
            }
            return
        }

        // Building the Swift object graph happens here, off the main thread.
        let result = Self.buildResult(handle: handle,
                                      rootURL: rootURL,
                                      displayName: displayName,
                                      startedAt: startedAt)
        dl_scan_free(handle)

        DispatchQueue.main.async { [weak self] in
            if let result {
                self?.completionHandler(.success(result))
            } else {
                self?.completionHandler(.failure(.resultUnavailable))
            }
        }
    }

    private func makeProgress(from p: DLScanProgress) -> ScanProgress {
        var rawPath = p.currentPath
        let path = withUnsafePointer(to: &rawPath) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: 1024) { cString in
                String(cString: cString)
            }
        }
        return ScanProgress(filesSeen: p.filesSeen,
                            dirsSeen: p.dirsSeen,
                            logicalBytes: p.logicalBytes,
                            allocatedBytes: p.allocatedBytes,
                            skipped: p.skipped,
                            elapsed: p.elapsed,
                            currentPath: path,
                            isFinished: p.finished != 0,
                            isCancelled: p.cancelled != 0)
    }

    private static func buildResult(handle: OpaquePointer,
                                    rootURL: URL,
                                    displayName: String,
                                    startedAt: Date) -> ScanResult? {
        var count: Int = 0
        guard let nodesPointer = dl_scan_nodes(handle, &count),
              let summaryPointer = dl_scan_summary(handle),
              count > 0 else {
            return nil
        }
        let summary = summaryPointer.pointee

        var all: [FileNode] = []
        all.reserveCapacity(count)
        for index in 0..<count {
            let raw = nodesPointer[index]
            let rawName = raw.name.map { String(cString: $0) } ?? ""
            let isRoot = index == 0
            let parentIndex = Int(raw.parent)
            let node = FileNode(id: index,
                                name: isRoot ? displayName : rawName,
                                flags: raw.flags,
                                errorCode: raw.errorCode,
                                depth: Int(raw.depth),
                                logicalSize: raw.logicalSize,
                                allocatedSize: raw.allocatedSize,
                                fileCount: Int(raw.fileCount),
                                ownLogicalSize: raw.ownLogicalSize,
                                ownAllocatedSize: raw.ownAllocatedSize,
                                parent: nil,
                                rootURL: isRoot ? rootURL : nil,
                                modifiedAt: raw.modifiedAt > 0
                                    ? Date(timeIntervalSince1970: TimeInterval(raw.modifiedAt))
                                    : nil)
            if parentIndex >= 0 && parentIndex < all.count {
                let parent = all[parentIndex]
                node.parent = parent
                parent.children.append(node)
            }
            all.append(node)
        }

        guard let root = all.first else { return nil }
        let optionalNodes: [FileNode?] = all.map { Optional($0) }

        let path = rootURL.path
        let volumePath: String?
        if path == "/" || path.hasPrefix("/Volumes/") {
            volumePath = path
        } else {
            volumePath = nil
        }

        return ScanResult(root: root,
                          rootURL: rootURL,
                          displayName: displayName,
                          nodes: optionalNodes,
                          createdAt: startedAt,
                          scanDuration: summary.duration,
                          skippedCount: Int(summary.skippedCount),
                          scannedEntries: Int(summary.scannedEntries),
                          directoryCount: Int(summary.directoryCount),
                          volumePath: volumePath)
    }
}
