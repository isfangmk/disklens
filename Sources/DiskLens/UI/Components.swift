import SwiftUI
import AppKit
import DiskLensKit

// MARK: - Window configuration

/// Reaches through to the hosting NSWindow so the title bar stays hidden while
/// the standard traffic-light buttons remain visible over our custom chrome,
/// and so the window can be dragged from any empty background area.
///
/// The window must stay opaque: making it non-opaque with a clear background
/// causes AppKit to drop the titlebar buttons from the rendered window (they
/// still exist in the accessibility tree, but are invisible).
struct WindowAccessor: NSViewRepresentable {
    final class ConfigView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.title = "DiskLens"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = true
            window.minSize = NSSize(width: 1180, height: 760)
            window.tabbingMode = .disallowed
            window.collectionBehavior.insert(.fullScreenPrimary)
        }
    }

    func makeNSView(context: Context) -> ConfigView {
        let view = ConfigView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    func updateNSView(_ nsView: ConfigView, context: Context) {}
}

// MARK: - Pointer tracking

/// A lightweight flipped NSView that reports hover and click positions in
/// SwiftUI coordinates. Used by the Canvas based charts for precise hit tests.
struct MouseArea: NSViewRepresentable {
    var pointingHand: Bool = true
    var onClick: ((CGPoint, Int) -> Void)?
    var onMove: ((CGPoint) -> Void)?
    var onExit: (() -> Void)?

    func makeNSView(context: Context) -> MouseTrackingView {
        let view = MouseTrackingView()
        apply(to: view)
        return view
    }

    func updateNSView(_ view: MouseTrackingView, context: Context) {
        apply(to: view)
    }

    private func apply(to view: MouseTrackingView) {
        view.pointingHand = pointingHand
        view.onClick = onClick
        view.onMove = onMove
        view.onExit = onExit
        view.refreshCursor()
    }
}

final class MouseTrackingView: NSView {
    var pointingHand: Bool = true {
        didSet {
            if oldValue != pointingHand { window?.invalidateCursorRects(for: self) }
        }
    }
    var onClick: ((CGPoint, Int) -> Void)?
    var onMove: ((CGPoint) -> Void)?
    var onExit: (() -> Void)?

    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    func refreshCursor() {
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: pointingHand ? .pointingHand : .arrow)
    }

    private func point(for event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    override func mouseEntered(with event: NSEvent) {
        onMove?(point(for: event))
    }

    override func mouseMoved(with event: NSEvent) {
        onMove?(point(for: event))
    }

    override func mouseExited(with event: NSEvent) {
        onExit?()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?(point(for: event), max(1, event.clickCount))
    }
}

// MARK: - Logo

/// The DiskLens mark: a gradient tile with a stylised lens inspecting a disk.
struct LogoMark: View {
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                .fill(
                    LinearGradient(colors: [Color(hex: 0x7CF5D2), Color(hex: 0x3F8CFF), Color(hex: 0x8B5CF6)],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing)
                )
            Canvas { context, canvasSize in
                let w = canvasSize.width
                let h = canvasSize.height
                let center = CGPoint(x: w * 0.44, y: h * 0.44)
                let ringRadius = w * 0.205
                let ringWidth = w * 0.088

                var ring = Path()
                ring.addArc(center: center, radius: ringRadius, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
                context.stroke(ring, with: .color(.white.opacity(0.96)), style: StrokeStyle(lineWidth: ringWidth, lineCap: .round))

                var handle = Path()
                handle.move(to: CGPoint(x: center.x + ringRadius * 0.74, y: center.y + ringRadius * 0.74))
                handle.addLine(to: CGPoint(x: w * 0.78, y: h * 0.78))
                context.stroke(handle, with: .color(.white.opacity(0.96)), style: StrokeStyle(lineWidth: ringWidth, lineCap: .round))

                // Lens glint
                let glint = CGRect(x: center.x - ringRadius * 0.52, y: center.y - ringRadius * 0.5, width: ringRadius * 0.42, height: ringRadius * 0.42)
                context.fill(Path(ellipseIn: glint), with: .color(Color(hex: 0x06251D).opacity(0.55)))
            }
            .padding(size * 0.06)
        }
        .frame(width: size, height: size)
        .shadow(color: Color(hex: 0x3F8CFF).opacity(0.35), radius: size * 0.22, x: 0, y: size * 0.08)
    }
}

// MARK: - Buttons

enum ActionButtonStyle {
    case primary
    case secondary
    case ghost
    case danger
    case glass

    func foreground(_ theme: Theme) -> Color {
        switch self {
        case .primary: return theme.accentText
        case .secondary: return theme.textPrimary
        case .ghost: return theme.textSecondary
        case .danger: return theme.red
        case .glass: return .white
        }
    }
}

struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.975
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct ActionButton: View {
    let title: String
    var symbol: String? = nil
    var style: ActionButtonStyle = .secondary
    var compact: Bool = false
    var fillWidth: Bool = false
    var minWidth: CGFloat? = nil
    var action: () -> Void

    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: compact ? 5 : 6) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: compact ? 10.5 : 12, weight: .semibold))
                }
                Text(title)
                    .font(.dl(compact ? 12 : 13, .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(style.foreground(theme))
            .padding(.horizontal, compact ? 11 : 15)
            .frame(minWidth: minWidth)
            .frame(height: compact ? 30 : 36)
            .frame(maxWidth: fillWidth ? .infinity : nil)
            .background(background)
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 9 : 10, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: compact ? 9 : 10, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .onHover { hovering = $0 }
    }

    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 9 : 10, style: .continuous)
        return shape.fill(backgroundFill)
    }

    private var backgroundFill: AnyShapeStyle {
        switch style {
        case .primary:
            if hovering {
                return AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x8AF7D8), Color(hex: 0x58E6C0)], startPoint: .top, endPoint: .bottom))
            }
            return AnyShapeStyle(LinearGradient(colors: [theme.accent, theme.accentStrong], startPoint: .top, endPoint: .bottom))
        case .secondary:
            return AnyShapeStyle(hovering ? theme.surfaceHover : theme.surfaceRaised)
        case .ghost:
            return AnyShapeStyle(hovering ? theme.surfaceHover : Color.clear)
        case .danger:
            return AnyShapeStyle(theme.red.opacity(hovering ? 0.20 : 0.12))
        case .glass:
            return AnyShapeStyle(Color.white.opacity(hovering ? 0.18 : 0.10))
        }
    }

    private var borderColor: Color {
        switch style {
        case .primary: return Color.white.opacity(0.18)
        case .secondary: return hovering ? theme.borderStrong : theme.border
        case .ghost: return .clear
        case .danger: return theme.red.opacity(0.28)
        case .glass: return Color.white.opacity(hovering ? 0.28 : 0.16)
        }
    }
}

/// Square icon-only button with hover feedback.
struct IconButton: View {
    let symbol: String
    var size: CGFloat = 32
    var iconSize: CGFloat = 12.5
    var tint: Color? = nil
    var help: String? = nil
    var action: () -> Void

    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundColor(tint ?? (hovering ? theme.textPrimary : theme.textSecondary))
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                        .fill(hovering ? theme.surfaceHover : theme.surfaceSunken.opacity(0.7))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle(scale: 0.94))
        .onHover { hovering = $0 }
        .help(help ?? "")
    }
}

// MARK: - Small building blocks

struct PillLabel: View {
    let text: String
    var symbol: String? = nil
    var color: Color
    var background: Color? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 9, weight: .bold))
            }
            Text(text).font(.dl(10.5, .semibold))
        }
        .foregroundColor(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(background ?? color.opacity(0.13)))
    }
}

struct SidebarSectionTitle: View {
    let title: String
    @Environment(\.theme) private var theme

    var body: some View {
        Text(title)
            .font(.dl(10.5, .bold))
            .tracking(1.6)
            .foregroundColor(theme.textTertiary)
            .padding(.horizontal, 10)
            .padding(.bottom, 2)
    }
}

/// Soft gradient icon tile used across sidebar, quick cards, lists and inspector.
struct IconTile: View {
    let symbol: String
    let rgb: RGBColor
    var size: CGFloat = 34
    var corner: CGFloat? = nil
    var iconScale: CGFloat = 0.46
    var solid: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner ?? size * 0.29, style: .continuous)
        ZStack {
            if solid {
                shape.fill(LinearGradient(colors: [rgb.lightened(0.12).color, rgb.darkened(0.08).color],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                shape.fill(LinearGradient(colors: [rgb.color(0.24), rgb.color(0.10)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.strokeBorder(rgb.color(0.22), lineWidth: 1)
            }
            Image(systemName: symbol)
                .font(.system(size: size * iconScale, weight: .semibold))
                .foregroundColor(solid ? .white : rgb.lightened(0.12).color)
        }
        .frame(width: size, height: size)
    }
}

/// A path rendered with middle truncation so both the start and file name stay readable.
struct MiddleTruncatedPath: View {
    let path: String
    var fontSize: CGFloat = 11.5
    var color: Color

    var body: some View {
        Text(path)
            .font(.dl(fontSize, .regular))
            .foregroundColor(color)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(path)
    }
}

/// A thin rounded progress bar with gradient fill.
struct UsageBar: View {
    let fraction: Double
    var height: CGFloat = 6
    var colors: [Color]
    var track: Color

    var body: some View {
        GeometryReader { geo in
            let clamped = min(1, max(0, fraction))
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(clamped > 0 ? height : 0, geo.size.width * clamped))
            }
        }
        .frame(height: height)
    }
}

// MARK: - Text helpers

enum TextMetrics {
    /// Rough pixel width estimate used for laying out hover tooltips.
    static func estimate(_ text: String, fontSize: CGFloat) -> CGFloat {
        var width: CGFloat = 0
        for scalar in text.unicodeScalars {
            if scalar.value >= 0x2E80 {
                width += fontSize
            } else if scalar.value == 32 {
                width += fontSize * 0.32
            } else if scalar.value >= 65 && scalar.value <= 90 {
                width += fontSize * 0.68
            } else {
                width += fontSize * 0.56
            }
        }
        return width
    }
}

/// Kind label used in the inspector and tooltips.
enum FileKinds {
    static func label(for node: FileNode) -> String {
        if node.isRoot {
            if let volume = node.rootURL?.path, volume == "/" || volume.hasPrefix("/Volumes/") {
                return "宗卷根目录"
            }
            return "扫描根目录"
        }
        if node.isMountPoint { return "挂载点 · 已跳过" }
        if node.isDirectory {
            if node.isPackage {
                let ext = (node.name as NSString).pathExtension.lowercased()
                switch ext {
                case "app": return "应用程序"
                case "framework", "xcframework": return "开发框架"
                case "bundle", "plugin", "kext", "appex", "xpc": return "插件包"
                case "photoslibrary", "photolibrary": return "照片图库"
                case "musiclibrary": return "音乐图库"
                case "tvlibrary", "imovielibrary": return "视频图库"
                case "rtfd", "pages", "key", "numbers": return "\(ext.uppercased()) 文稿包"
                default: return "包 · .\(ext)"
                }
            }
            if node.isSymlink { return "符号链接" }
            return "文件夹"
        }
        if node.isSymlink { return "符号链接" }
        let ext = (node.name as NSString).pathExtension.lowercased()
        if ext.isEmpty { return "文件" }
        switch ext {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp", "svg", "raw", "cr2", "nef", "psd", "ai", "sketch", "fig", "icns":
            return "图像 · \(ext.uppercased())"
        case "mp4", "mov", "mkv", "avi", "webm", "m4v", "flv":
            return "影片 · \(ext.uppercased())"
        case "mp3", "wav", "flac", "aac", "m4a", "ogg", "aiff", "alac":
            return "音频 · \(ext.uppercased())"
        case "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "zst", "tgz":
            return "压缩包 · \(ext.uppercased())"
        case "dmg", "iso", "img", "pkg", "mpkg":
            return "磁盘映像 · \(ext.uppercased())"
        case "pdf": return "PDF 文稿"
        case "swift", "js", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "c", "cc", "cpp", "h", "hpp", "java", "kt", "json", "yml", "yaml", "toml", "xml", "html", "css", "scss", "sh", "zsh", "sql":
            return "代码 · \(ext.uppercased())"
        case "txt", "md", "rtf", "doc", "docx", "ppt", "pptx", "xls", "xlsx", "csv":
            return "文稿 · \(ext.uppercased())"
        case "ttf", "otf", "woff", "woff2", "ttc":
            return "字体 · \(ext.uppercased())"
        case "log": return "日志文件"
        case "plist": return "属性列表"
        case "db", "sqlite", "sqlite3": return "数据库"
        case "exe", "msi", "bat", "cmd": return "Windows 程序"
        case "dylib", "so", "a": return "动态库 · \(ext)"
        case "o": return "目标文件"
        default: return "\(ext.uppercased()) 文件"
        }
    }
}
