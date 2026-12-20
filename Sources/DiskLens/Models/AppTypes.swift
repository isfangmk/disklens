import Foundation
import DiskLensKit

// MARK: - App version

enum AppVersion {
    /// Marketing version shown in the UI. It comes from the app bundle's
    /// `CFBundleShortVersionString`, which `scripts/build_app.sh` fills in from
    /// the repository's VERSION file — the same value that names the DMG and
    /// has to match the `v*` release tag. Falls back to "dev" for unbundled runs.
    static var display: String {
        let value = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "dev" : trimmed
    }
}

// MARK: - Navigation & appearance

enum AppRoute: Equatable {
    case overview
    case analyze
    case insights
    case changes
    case cleanup
}

enum InsightsSection: String, CaseIterable, Identifiable {
    case types
    case time

    var id: String { rawValue }

    var title: String {
        switch self {
        case .types: return "类型分布"
        case .time: return "时间筛选"
        }
    }

    var symbol: String {
        switch self {
        case .types: return "square.grid.2x2.fill"
        case .time: return "clock.arrow.circlepath"
        }
    }
}

enum ExplorerViewMode: String, CaseIterable, Identifiable {
    case treemap
    case sunburst
    case list
    case largeFiles

    var id: String { rawValue }

    var title: String {
        switch self {
        case .treemap: return "矩形树图"
        case .sunburst: return "旭日图"
        case .list: return "列表"
        case .largeFiles: return "大文件"
        }
    }

    var symbol: String {
        switch self {
        case .treemap: return "square.grid.2x2"
        case .sunburst: return "chart.pie"
        case .list: return "list.bullet"
        case .largeFiles: return "doc.text.magnifyingglass"
        }
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case dark
    case light
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: return "深色外观"
        case .light: return "浅色外观"
        case .system: return "跟随系统"
        }
    }

    var symbol: String {
        switch self {
        case .dark: return "moon.stars.fill"
        case .light: return "sun.max.fill"
        case .system: return "circle.lefthalf.filled"
        }
    }
}

// MARK: - Volumes, quick locations, history

struct VolumeInfo: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL
    let total: UInt64
    let available: UInt64
    let isInternal: Bool
    let isLocal: Bool
    let fileSystem: String

    var used: UInt64 { total > available ? total - available : 0 }
    var usedFraction: Double { total > 0 ? min(1, max(0, Double(used) / Double(total))) : 0 }
    var freeFraction: Double { max(0, 1 - usedFraction) }
    var isRoot: Bool { id == "/" }
    var symbol: String { isInternal ? "internaldrive.fill" : "externaldrive.fill" }
    var kindLabel: String { isInternal ? "内置磁盘" : "外置宗卷" }
}

struct QuickLocation: Identifiable, Equatable {
    let id: String
    let title: String
    let descriptor: String
    let url: URL
    let symbol: String
    let paletteIndex: Int

    var path: String { url.standardizedFileURL.path }

    static func catalog() -> [QuickLocation] {
        gridSpecs.compactMap(makeLocation)
    }

    static func sidebarCatalog() -> [QuickLocation] {
        sidebarSpecs.compactMap(makeLocation)
    }

    private static let gridSpecs: [(id: String, title: String, descriptor: String, path: String, symbol: String, palette: Int)] = [
        ("apps", "应用程序", "已安装的应用与工具", "/Applications", "square.grid.2x2.fill", 1),
        ("desktop", "桌面", "桌面上的文件与文件夹", "~/Desktop", "desktopcomputer", 2),
        ("downloads", "下载", "浏览器下载与安装包", "~/Downloads", "arrow.down.circle.fill", 0),
        ("documents", "文稿", "工作与个人文档", "~/Documents", "doc.text.fill", 4),
        ("library", "资源库", "应用缓存与支持文件", "~/Library", "books.vertical.fill", 3),
        ("pictures", "图片", "照片与图像素材", "~/Pictures", "photo.fill", 6),
        ("movies", "影片", "视频与屏幕录制", "~/Movies", "film.fill", 9),
        ("music", "音乐", "音乐资料库", "~/Music", "music.note", 5)
    ]

    private static let sidebarSpecs: [(id: String, title: String, descriptor: String, path: String, symbol: String, palette: Int)] = [
        ("home", "个人目录", "主文件夹", "~", "house.fill", 0),
        ("apps", "应用程序", "已安装的应用与工具", "/Applications", "square.grid.2x2.fill", 1),
        ("downloads", "下载", "浏览器下载与安装包", "~/Downloads", "arrow.down.circle.fill", 4),
        ("trash", "废纸篓", "已删除但未清空的文件", "~/.Trash", "trash.fill", 8)
    ]

    private static func makeLocation(_ spec: (id: String, title: String, descriptor: String, path: String, symbol: String, palette: Int)) -> QuickLocation? {
        let expanded = (spec.path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        return QuickLocation(id: spec.id, title: spec.title, descriptor: spec.descriptor, url: url, symbol: spec.symbol, paletteIndex: spec.palette)
    }
}

struct ScanHistoryEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let path: String
    let displayName: String
    let allocatedBytes: UInt64
    let fileCount: Int
    let date: Date
    let duration: Double
    let isVolume: Bool
}

// MARK: - Overview slices & toasts

struct HeroSlice: Identifiable, Equatable {
    let id: String
    let name: String
    let bytes: UInt64
    let rgb: RGBColor
    let isFree: Bool
    let isOther: Bool
    let nodeID: Int?
}

enum ToastStyle {
    case success
    case info
    case error
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let symbol: String
    let style: ToastStyle
}
