import Foundation
import Darwin

/// Why a directory could not be fully read during a scan.
public enum ScanCoverageReason: String, Equatable {
    case permissionDenied
    case notFound
    case inputOutput
    case outOfMemory
    case other

    public var title: String {
        switch self {
        case .permissionDenied: return "没有访问权限"
        case .notFound: return "项目已不存在"
        case .inputOutput: return "读取失败"
        case .outOfMemory: return "内存不足"
        case .other: return "其他错误"
        }
    }
}

public struct ScanCoverageSample: Identifiable, Equatable {
    public let path: String
    public let relativePath: String
    public let reason: ScanCoverageReason
    public let errorCode: UInt32
    public let isDirectory: Bool

    public var id: String { path }

    public init(path: String,
                relativePath: String,
                reason: ScanCoverageReason,
                errorCode: UInt32,
                isDirectory: Bool) {
        self.path = path
        self.relativePath = relativePath
        self.reason = reason
        self.errorCode = errorCode
        self.isDirectory = isDirectory
    }
}

/// What a scan could not read, derived entirely from the error-marked nodes
/// already present in `ScanResult`.
///
/// The engine counts every skipped item, but only failed directories are kept
/// as nodes. `locatedCount` is therefore the number of locations that can be
/// listed, while `unlocatedCount` is the remaining engine-reported skips
/// (directory entries that failed before a node could be created).
public struct ScanCoverage: Equatable {
    public let skippedCount: Int
    public let locatedCount: Int
    public let permissionDeniedCount: Int
    public let notFoundCount: Int
    public let inputOutputCount: Int
    public let outOfMemoryCount: Int
    public let otherCount: Int
    public let samples: [ScanCoverageSample]
    public let sampleLimit: Int

    public var unlocatedCount: Int { max(0, skippedCount - locatedCount) }
    public var issueCount: Int { locatedCount + unlocatedCount }
    public var isComplete: Bool { locatedCount == 0 && skippedCount == 0 }
    public var hasLocatedIssues: Bool { locatedCount > 0 }

    public init(skippedCount: Int,
                locatedCount: Int,
                permissionDeniedCount: Int,
                notFoundCount: Int,
                inputOutputCount: Int,
                outOfMemoryCount: Int,
                otherCount: Int,
                samples: [ScanCoverageSample],
                sampleLimit: Int) {
        self.skippedCount = skippedCount
        self.locatedCount = locatedCount
        self.permissionDeniedCount = permissionDeniedCount
        self.notFoundCount = notFoundCount
        self.inputOutputCount = inputOutputCount
        self.outOfMemoryCount = outOfMemoryCount
        self.otherCount = otherCount
        self.samples = samples
        self.sampleLimit = sampleLimit
    }

    public static let complete = ScanCoverage(skippedCount: 0,
                                              locatedCount: 0,
                                              permissionDeniedCount: 0,
                                              notFoundCount: 0,
                                              inputOutputCount: 0,
                                              outOfMemoryCount: 0,
                                              otherCount: 0,
                                              samples: [],
                                              sampleLimit: 0)

    public static func analyze(_ result: ScanResult, sampleLimit: Int = 20) -> ScanCoverage {
        let limit = max(0, sampleLimit)
        var located = 0
        var permissionDenied = 0
        var notFound = 0
        var inputOutput = 0
        var outOfMemory = 0
        var other = 0
        var errorNodes: [FileNode] = []

        for case let node? in result.nodes where node.hasReadError {
            located += 1
            errorNodes.append(node)
            switch reason(for: node.errorCode) {
            case .permissionDenied: permissionDenied += 1
            case .notFound: notFound += 1
            case .inputOutput: inputOutput += 1
            case .outOfMemory: outOfMemory += 1
            case .other: other += 1
            }
        }

        errorNodes.sort { lhs, rhs in
            if lhs.depth != rhs.depth { return lhs.depth < rhs.depth }
            return lhs.relativePath < rhs.relativePath
        }
        let samples = errorNodes.prefix(limit).map { node in
            ScanCoverageSample(path: node.fullPath,
                               relativePath: node.relativePath,
                               reason: reason(for: node.errorCode),
                               errorCode: node.errorCode,
                               isDirectory: node.isDirectory)
        }

        return ScanCoverage(skippedCount: result.skippedCount,
                            locatedCount: located,
                            permissionDeniedCount: permissionDenied,
                            notFoundCount: notFound,
                            inputOutputCount: inputOutput,
                            outOfMemoryCount: outOfMemory,
                            otherCount: other,
                            samples: Array(samples),
                            sampleLimit: limit)
    }

    public static func reason(for errorCode: UInt32) -> ScanCoverageReason {
        switch Int32(bitPattern: errorCode) {
        case EACCES, EPERM: return .permissionDenied
        case ENOENT: return .notFound
        case EIO: return .inputOutput
        case ENOMEM: return .outOfMemory
        default: return .other
        }
    }
}
