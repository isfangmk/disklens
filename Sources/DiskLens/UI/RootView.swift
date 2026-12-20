import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DiskLensKit

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var systemScheme
    @AppStorage("disklens.appearance") private var appearanceRaw: String = AppearanceMode.dark.rawValue
    @State private var dropTargeted = false

    private var appearance: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .dark
    }

    private var effectiveScheme: ColorScheme {
        switch appearance {
        case .dark: return .dark
        case .light: return .light
        case .system: return systemScheme
        }
    }

    private var theme: Theme { Theme(scheme: effectiveScheme) }

    private var appearanceBinding: Binding<AppearanceMode> {
        Binding(get: { appearance }, set: { appearanceRaw = $0.rawValue })
    }

    private var contentKey: String {
        if model.route == .analyze && model.isScanning { return "scanning" }
        guard model.scanResult != nil else { return "overview" }
        switch model.route {
        case .analyze: return "analyze"
        case .insights: return "insights"
        case .changes: return "changes"
        case .cleanup: return "cleanup"
        case .overview: return "overview"
        }
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(get: { model.pendingDelete != nil },
                set: { newValue in if !newValue { model.pendingDelete = nil } })
    }

    private var deleteAlertMessage: String {
        guard let node = model.pendingDelete else { return "" }
        return "「\(node.name)」将被移到废纸篓，释放 \(ByteFormat.string(node.size))。你可以稍后在访达的废纸篓中恢复它。"
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            theme.background.ignoresSafeArea()
            ambientBackground

            HStack(spacing: 0) {
                SidebarView()
                VStack(spacing: 0) {
                    TopBarView(appearance: appearanceBinding)
                    ZStack {
                        if contentKey == "scanning" {
                            ScanningView().transition(.opacity)
                        } else if contentKey == "analyze" {
                            AnalyzeView().transition(.opacity)
                        } else if contentKey == "insights" {
                            InsightsView().transition(.opacity)
                        } else if contentKey == "changes" {
                            ChangesView().transition(.opacity)
                        } else if contentKey == "cleanup" {
                            CleanupView().transition(.opacity)
                        } else {
                            OverviewView().transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            if let toast = model.toast {
                ToastView(toast: toast)
                    .padding(.bottom, 26)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(5)
            }
        }
        .environment(\.theme, theme)
        .preferredColorScheme(appearance == .system ? nil : effectiveScheme)
        .frame(minWidth: 1180, minHeight: 760)
        .background(WindowAccessor())
        .overlay(dropOverlay)
        .alert("移到废纸篓？", isPresented: deleteAlertBinding) {
            Button("取消", role: .cancel) { model.pendingDelete = nil }
            Button("移到废纸篓", role: .destructive) { model.confirmDelete() }
        } message: {
            Text(deleteAlertMessage)
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .onReceive(NotificationCenter.default.publisher(for: .dlOpenFolder)) { _ in
            model.openFolderPicker()
        }
        .onReceive(NotificationCenter.default.publisher(for: .dlRescan)) { _ in
            if model.scanResult != nil {
                model.rescan()
            } else if !model.isScanning {
                model.scanSelectedVolume()
            }
        }
        .animation(.easeInOut(duration: 0.22), value: contentKey)
        .animation(.easeInOut(duration: 0.18), value: dropTargeted)
    }

    private var ambientBackground: some View {
        GeometryReader { geo in
            ZStack {
                RadialGradient(colors: [theme.accent.opacity(theme.isDark ? 0.055 : 0.05), Color.clear],
                               center: .topTrailing, startRadius: 0, endRadius: 640)
                RadialGradient(colors: [theme.violet.opacity(theme.isDark ? 0.05 : 0.035), Color.clear],
                               center: .bottomTrailing, startRadius: 0, endRadius: 560)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var dropOverlay: some View {
        if dropTargeted {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(theme.accent.opacity(0.06))
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 2.5, dash: [10, 8]))
                VStack(spacing: 10) {
                    ZStack {
                        Circle().fill(theme.accent).frame(width: 52, height: 52)
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(theme.accentText)
                    }
                    Text("松开以分析这个文件夹")
                        .font(.dl(17, .bold))
                        .foregroundColor(theme.textPrimary)
                    Text("DiskLens 只会读取文件大小与名称，不会修改任何内容")
                        .font(.dl(12, .regular))
                        .foregroundColor(theme.textSecondary)
                }
                .padding(.horizontal, 30)
                .padding(.vertical, 24)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(theme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
                .shadow(color: theme.shadow, radius: 26, x: 0, y: 12)
            }
            .padding(16)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            var resolved: URL?
            if let data = item as? Data {
                resolved = URL(dataRepresentation: data, relativeTo: nil)
            } else if let url = item as? URL {
                resolved = url
            } else if let string = item as? String {
                resolved = URL(string: string)
            }
            guard let url = resolved else { return }
            DispatchQueue.main.async {
                dropTargeted = false
                model.handleDroppedURL(url)
            }
        }
        return true
    }
}

struct ToastView: View {
    let toast: ToastMessage
    @Environment(\.theme) private var theme

    private var tint: Color {
        switch toast.style {
        case .success: return theme.accent
        case .info: return theme.blue
        case .error: return theme.red
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: toast.symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(tint)
            Text(toast.text)
                .font(.dl(12.5, .semibold))
                .foregroundColor(theme.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(
            Capsule()
                .fill(theme.isDark ? Color(hex: 0x172233) : Color.white)
        )
        .overlay(
            Capsule()
                .strokeBorder(theme.borderStrong, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(theme.isDark ? 0.45 : 0.16), radius: 18, x: 0, y: 8)
    }
}
