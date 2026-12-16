import SwiftUI

extension Notification.Name {
    static let dlOpenFolder = Notification.Name("disklens.openFolder")
    static let dlRescan = Notification.Name("disklens.rescan")
    static let dlFocusSearch = Notification.Name("disklens.focusSearch")
    static let dlSetViewMode = Notification.Name("disklens.setViewMode")
}

@main
struct DiskLensApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1460, height: 920)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("打开文件夹…") {
                    NotificationCenter.default.post(name: .dlOpenFolder, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(after: .newItem) {
                Button("重新扫描") {
                    NotificationCenter.default.post(name: .dlRescan, object: nil)
                }
                .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button("搜索") {
                    NotificationCenter.default.post(name: .dlFocusSearch, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)
            }
            CommandMenu("视图") {
                ForEach(Array(ExplorerViewMode.allCases.enumerated()), id: \.element.id) { index, mode in
                    Button(mode.title) {
                        NotificationCenter.default.post(name: .dlSetViewMode, object: mode.rawValue)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
            }
        }
    }
}
