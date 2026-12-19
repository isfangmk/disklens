import Foundation

/// How careful the user should be before cleaning an item.
public enum CleanupRisk: String, Equatable, CaseIterable {
    /// Derived data or caches that are regenerated / re-downloaded as needed.
    case safe
    /// Caches, logs or old downloads that are usually safe but worth a look.
    case review
    /// Shown for information only; DiskLens never deletes these in-app.
    case viewOnly
}

/// The action the UI offers for a cleanup suggestion.
public enum CleanupAction: String, Equatable {
    /// Move each matched item to the Trash through the usual confirmation flow.
    case moveToTrash
    /// Just show the item and offer to open the Trash in Finder.
    case openTrash
}

/// One file or folder matched by a cleanup rule.
public struct CleanupMatch: Identifiable, Equatable {
    public let node: FileNode

    public var id: Int { node.id }
    public var nodeID: Int { node.id }
    public var name: String { node.name }
    public var path: String { node.fullPath }
    public var size: UInt64 { node.size }
    public var modifiedAt: Date? { node.modifiedAt }
    public var isDirectory: Bool { node.isDirectory }

    public init(node: FileNode) {
        self.node = node
    }

    public static func == (lhs: CleanupMatch, rhs: CleanupMatch) -> Bool {
        lhs.node === rhs.node
    }
}

/// A rule hit with all of its matched locations.
public struct CleanupSuggestion: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let risk: CleanupRisk
    public let reason: String
    public let action: CleanupAction
    public let matches: [CleanupMatch]
    public let totalSize: UInt64

    public var nodeIDs: [Int] { matches.map { $0.nodeID } }

    public static func == (lhs: CleanupSuggestion, rhs: CleanupSuggestion) -> Bool {
        lhs.id == rhs.id && lhs.matches == rhs.matches
    }
}

/// Turns a `ScanResult` into ranked cleanup suggestions.
///
/// All rules are a fixed whitelist of paths relative to the user's home
/// directory. Locations are only looked up through `ScanResult.node(atPath:)`:
/// nothing outside the current scan is examined, no file content is read and no
/// filesystem or network access is performed here. Suggestions whose location
/// is missing from the scan, or whose matched items are empty, are omitted.
public struct CleanupAdvisor {
    /// Old downloads must be strictly larger than 100 MB (decimal, matching the
    /// app's Finder-style byte formatting).
    public static let defaultOldDownloadMinimumSize: UInt64 = 100 * 1_000_000
    /// Old downloads must not have been modified for more than 180 days.
    public static let defaultOldDownloadMinimumAge: TimeInterval = 180 * 24 * 60 * 60
    /// At most this many old downloads are suggested, largest first.
    public static let defaultOldDownloadLimit = 20

    public let homeDirectory: URL
    public let oldDownloadMinimumSize: UInt64
    public let oldDownloadMinimumAge: TimeInterval
    public let oldDownloadLimit: Int

    public init(homeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
                oldDownloadMinimumSize: UInt64 = CleanupAdvisor.defaultOldDownloadMinimumSize,
                oldDownloadMinimumAge: TimeInterval = CleanupAdvisor.defaultOldDownloadMinimumAge,
                oldDownloadLimit: Int = CleanupAdvisor.defaultOldDownloadLimit) {
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.oldDownloadMinimumSize = oldDownloadMinimumSize
        self.oldDownloadMinimumAge = oldDownloadMinimumAge
        self.oldDownloadLimit = oldDownloadLimit
    }

    public func suggestions(for result: ScanResult, now: Date = Date()) -> [CleanupSuggestion] {
        var output: [CleanupSuggestion] = []

        func append(ruleID: String,
                    title: String,
                    risk: CleanupRisk,
                    reason: String,
                    action: CleanupAction,
                    matches: [CleanupMatch]) {
            guard !matches.isEmpty else { return }
            let total = matches.reduce(UInt64(0)) { $0 + $1.size }
            guard total > 0 else { return }
            output.append(CleanupSuggestion(id: ruleID,
                                            title: title,
                                            risk: risk,
                                            reason: reason,
                                            action: action,
                                            matches: matches,
                                            totalSize: total))
        }

        // 1. Xcode DerivedData
        append(ruleID: "xcode-derived-data",
               title: "Xcode DerivedData",
               risk: .safe,
               reason: "构建中间产物，删除后下次构建会自动重建。",
               action: .moveToTrash,
               matches: compactMatches(["Library/Developer/Xcode/DerivedData"], in: result))

        // 2. Xcode DeviceSupport (existing paths merged into one suggestion)
        append(ruleID: "xcode-device-support",
               title: "Xcode DeviceSupport",
               risk: .safe,
               reason: "旧设备调试符号，连接设备时会重新生成。",
               action: .moveToTrash,
               matches: compactMatches([
                   "Library/Developer/Xcode/iOS DeviceSupport",
                   "Library/Developer/Xcode/watchOS DeviceSupport",
                   "Library/Developer/Xcode/tvOS DeviceSupport"
               ], in: result))

        // 3. Development tool caches (merged into one suggestion)
        append(ruleID: "dev-tool-caches",
               title: "开发工具缓存",
               risk: .safe,
               reason: "包管理器下载缓存，删除后可重新下载。",
               action: .moveToTrash,
               matches: compactMatches([
                   ".npm/_cacache",
                   "Library/Caches/Homebrew",
                   "Library/Caches/pip",
                   "Library/Caches/CocoaPods"
               ], in: result))

        // 4. Application caches
        append(ruleID: "app-caches",
               title: "应用缓存",
               risk: .review,
               reason: "应用缓存目录，删除后部分应用需重新登录或重新加载数据。",
               action: .moveToTrash,
               matches: compactMatches(["Library/Caches"], in: result))

        // 5. Logs
        append(ruleID: "logs",
               title: "日志",
               risk: .review,
               reason: "诊断日志，删除后通常不影响使用，但保留有助于排查问题。",
               action: .moveToTrash,
               matches: compactMatches(["Library/Logs"], in: result))

        // 6. Old downloads: > 100 MB and untouched for > 180 days, top 20 by size
        append(ruleID: "old-downloads",
               title: "旧下载",
               risk: .review,
               reason: "超过 100 MB 且 180 天以上未修改的下载文件，删除前请确认。",
               action: .moveToTrash,
               matches: oldDownloadMatches(in: result, now: now))

        // 7. Trash: view only, never emptied in-app
        append(ruleID: "trash",
               title: "废纸篓",
               risk: .viewOnly,
               reason: "已删除但未清空的项目，仅显示占用；请打开废纸篓后手动清空。",
               action: .openTrash,
               matches: compactMatches([".Trash"], in: result))

        return output
    }

    // MARK: - Rule helpers

    private func compactMatches(_ relativePaths: [String], in result: ScanResult) -> [CleanupMatch] {
        var matches: [CleanupMatch] = []
        for relative in relativePaths {
            guard let node = result.node(atPath: path(for: relative)),
                  !node.isRemoved,
                  node.size > 0 else { continue }
            matches.append(CleanupMatch(node: node))
        }
        return matches
    }

    private func oldDownloadMatches(in result: ScanResult, now: Date) -> [CleanupMatch] {
        guard oldDownloadLimit > 0,
              let downloads = result.node(atPath: path(for: "Downloads")),
              !downloads.isRemoved,
              downloads.isDirectory else {
            return []
        }
        let cutoff = now.addingTimeInterval(-oldDownloadMinimumAge)
        var candidates: [FileNode] = []
        // Single traversal of the Downloads subtree; only files whose modified
        // time and size pass the thresholds are collected.
        var stack: [FileNode] = [downloads]
        while let current = stack.popLast() {
            for child in current.children where !child.isRemoved {
                if child.isDirectory {
                    stack.append(child)
                } else if child.size > oldDownloadMinimumSize,
                          let modified = child.modifiedAt,
                          modified < cutoff {
                    candidates.append(child)
                }
            }
        }
        candidates.sort { lhs, rhs in
            if lhs.size != rhs.size { return lhs.size > rhs.size }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id < rhs.id
        }
        return candidates.prefix(oldDownloadLimit).map { CleanupMatch(node: $0) }
    }

    private func path(for relativePath: String) -> String {
        homeDirectory.appendingPathComponent(relativePath).standardizedFileURL.path
    }
}
