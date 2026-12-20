import Foundation
import DiskLensKit

/// Optional launch-time automation read from `DISKLENS_*` environment
/// variables. It drives the screenshot scripts and end-to-end checks without
/// adding any UI surface to the app.
///
/// Result overrides are applied exactly once, right after the first scan
/// finishes; later interactive scans (rescan, opening another folder) behave
/// like a normal launch. `DISKLENS_AUTOSCAN` is the only option that starts
/// work on its own.
struct LaunchOptions: Equatable {
    enum Autoscan: Equatable {
        /// Raw path (may contain `~`), optional display name override and an
        /// explicit "treat as volume" choice (`nil` = infer from mounted volumes).
        case path(String, displayName: String?, treatAsVolume: Bool?)
    }

    var autoscan: Autoscan?
    var viewMode: ExplorerViewMode?
    var folderPath: String?
    var focusPath: String?
    var searchText: String?
    /// Optional initial page after the first scan completes (for example
    /// `overview` for launch screenshots or `cleanup` for the advisor).
    var initialRoute: AppRoute?
    /// Optional initial state for the insights page.
    var insightsSection: InsightsSection?
    var insightsCategory: FileCategory?
    var insightsFilter: FileTimeFilter?

    /// True when any option needs to be applied after the first scan.
    var hasResultOverrides: Bool {
        viewMode != nil || folderPath != nil || focusPath != nil || searchText != nil
            || insightsSection != nil || insightsCategory != nil || insightsFilter != nil
    }

    static func fromEnvironment(_ env: [String: String] = ProcessInfo.processInfo.environment) -> LaunchOptions {
        let autoscan: Autoscan?
        if let rawPath = env["DISKLENS_AUTOSCAN"]?.trimmingCharacters(in: .whitespaces), !rawPath.isEmpty {
            let explicitVolume: Bool?
            if let raw = env["DISKLENS_AUTOSCAN_VOLUME"], !raw.isEmpty {
                explicitVolume = raw == "1" || raw.lowercased() == "true"
            } else {
                explicitVolume = nil
            }
            let nameOverride = env["DISKLENS_AUTOSCAN_NAME"].flatMap { $0.isEmpty ? nil : $0 }
            autoscan = .path(rawPath, displayName: nameOverride, treatAsVolume: explicitVolume)
        } else {
            autoscan = nil
        }
        let route: AppRoute?
        switch env["DISKLENS_ROUTE"] {
        case "overview": route = .overview
        case "analyze": route = .analyze
        case "insights": route = .insights
        case "changes": route = .changes
        case "cleanup": route = .cleanup
        default: route = nil
        }
        let insightsFilter: FileTimeFilter?
        switch env["DISKLENS_INSIGHTS_FILTER"] {
        case "recent7": insightsFilter = .recent7Days
        case "recent30": insightsFilter = .recent30Days
        case "older180": insightsFilter = .olderThan180Days
        case "older365": insightsFilter = .olderThanOneYear
        case "largeOld": insightsFilter = .largeAndOld
        default: insightsFilter = nonEmpty(env["DISKLENS_INSIGHTS_FILTER"]).flatMap { FileTimeFilter(rawValue: $0) }
        }
        return LaunchOptions(autoscan: autoscan,
                             viewMode: env["DISKLENS_VIEW"].flatMap(ExplorerViewMode.init(rawValue:)),
                             folderPath: nonEmpty(env["DISKLENS_FOLDER"]),
                             focusPath: nonEmpty(env["DISKLENS_FOCUS"]),
                             searchText: nonEmpty(env["DISKLENS_SEARCH"]),
                             initialRoute: route,
                             insightsSection: nonEmpty(env["DISKLENS_INSIGHTS_SECTION"]).flatMap(InsightsSection.init(rawValue:)),
                             insightsCategory: nonEmpty(env["DISKLENS_INSIGHTS_CATEGORY"]).flatMap { FileCategory(rawValue: $0) },
                             insightsFilter: insightsFilter)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}
