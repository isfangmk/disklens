import SwiftUI
import AppKit
import DiskLensKit

// MARK: - RGB colour model (used for Canvas drawing and colour mixing)

struct RGBColor: Equatable, Hashable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    init(_ hex: UInt32) {
        self.r = Double((hex >> 16) & 0xFF) / 255.0
        self.g = Double((hex >> 8) & 0xFF) / 255.0
        self.b = Double(hex & 0xFF) / 255.0
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

    func color(_ opacity: Double) -> Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }

    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }

    func mixed(with other: RGBColor, amount: Double) -> RGBColor {
        let t = min(1, max(0, amount))
        return RGBColor(r: r + (other.r - r) * t,
                        g: g + (other.g - g) * t,
                        b: b + (other.b - b) * t)
    }

    func lightened(_ amount: Double) -> RGBColor { mixed(with: RGBColor(0xFFFFFF), amount: amount) }
    func darkened(_ amount: Double) -> RGBColor { mixed(with: RGBColor(0x000000), amount: amount) }

    /// Perceived brightness in 0...1, used to pick readable label colours.
    var luminance: Double {
        func channel(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }

    var isLight: Bool { luminance > 0.42 }
}

// MARK: - Theme

struct Theme {
    let scheme: ColorScheme
    var isDark: Bool { scheme == .dark }

    let background: Color
    let sidebar: Color
    let surface: Color
    let surfaceRaised: Color
    let surfaceHover: Color
    let surfaceSunken: Color
    let border: Color
    let borderStrong: Color
    let divider: Color
    let textPrimary: Color
    let textSecondary: Color
    let textTertiary: Color
    let accent: Color
    let accentStrong: Color
    let accentSoft: Color
    let accentText: Color
    let blue: Color
    let violet: Color
    let pink: Color
    let orange: Color
    let amber: Color
    let red: Color
    let green: Color
    let cyan: Color
    let track: Color
    let selection: Color
    let shadow: Color
    let heroBase: Color

    static let categoryPalette: [RGBColor] = [
        RGBColor(0x5EEAD4), // teal
        RGBColor(0x60A5FA), // blue
        RGBColor(0xA78BFA), // violet
        RGBColor(0xF472B6), // pink
        RGBColor(0xFBBF24), // amber
        RGBColor(0xFB923C), // orange
        RGBColor(0x4ADE80), // green
        RGBColor(0x22D3EE), // cyan
        RGBColor(0xFB7185), // coral
        RGBColor(0x818CF8), // indigo
        RGBColor(0xA3E635), // lime
        RGBColor(0xE879F9)  // fuchsia
    ]

    static let aggregateColor = RGBColor(0x64748B)
    static let aggregateColorLight = RGBColor(0x94A3B8)

    static func category(_ index: Int) -> RGBColor {
        guard !categoryPalette.isEmpty else { return aggregateColor }
        let safe = ((index % categoryPalette.count) + categoryPalette.count) % categoryPalette.count
        return categoryPalette[safe]
    }

    static func shade(forTopIndex topIndex: Int, nodeID: Int, depth: Int, aggregate: Bool) -> RGBColor {
        var base: RGBColor
        if aggregate {
            base = aggregateColor
        } else {
            base = category(topIndex)
        }
        // Slightly vary the top-level brightness for a richer mosaic.
        let variation = (Double((nodeID * 37 + topIndex * 13) & 7) / 7.0 - 0.5) * 0.07
        base = base.mixed(with: RGBColor(0xFFFFFF), amount: max(0, variation))
        base = base.mixed(with: RGBColor(0x000000), amount: max(0, -variation))
        let darkenByDepth = [0.0, 0.10, 0.20, 0.29]
        let amount = darkenByDepth[min(depth, darkenByDepth.count - 1)]
        return base.darkened(amount)
    }

    init(scheme: ColorScheme) {
        self.scheme = scheme
        if scheme == .dark {
            background = Color(hex: 0x080C12)
            sidebar = Color(hex: 0x0B1018)
            surface = Color(hex: 0x101722)
            surfaceRaised = Color(hex: 0x16202F)
            surfaceHover = Color(hex: 0x1B2638)
            surfaceSunken = Color(hex: 0x0B111A)
            border = Color.white.opacity(0.075)
            borderStrong = Color.white.opacity(0.13)
            divider = Color.white.opacity(0.06)
            textPrimary = Color(hex: 0xF2F6FC)
            textSecondary = Color(hex: 0x99A7BD)
            textTertiary = Color(hex: 0x64728A)
            accent = Color(hex: 0x6FF2CB)
            accentStrong = Color(hex: 0x3FDDB4)
            accentSoft = Color(hex: 0x6FF2CB).opacity(0.14)
            accentText = Color(hex: 0x042018)
            blue = Color(hex: 0x60A5FA)
            violet = Color(hex: 0xA78BFA)
            pink = Color(hex: 0xF472B6)
            orange = Color(hex: 0xFB923C)
            amber = Color(hex: 0xFBBF24)
            red = Color(hex: 0xFB7185)
            green = Color(hex: 0x4ADE80)
            cyan = Color(hex: 0x22D3EE)
            track = Color(hex: 0x1B2636)
            selection = Color(hex: 0x6FF2CB).opacity(0.15)
            shadow = Color.black.opacity(0.36)
            heroBase = Color(hex: 0x0D1624)
        } else {
            background = Color(hex: 0xF3F6FA)
            sidebar = Color(hex: 0xEBF0F6)
            surface = Color(hex: 0xFFFFFF)
            surfaceRaised = Color(hex: 0xFFFFFF)
            surfaceHover = Color(hex: 0xF1F5FA)
            surfaceSunken = Color(hex: 0xEDF1F7)
            border = Color(hex: 0x0B1B32).opacity(0.08)
            borderStrong = Color(hex: 0x0B1B32).opacity(0.16)
            divider = Color(hex: 0x0B1B32).opacity(0.07)
            textPrimary = Color(hex: 0x0F1B2D)
            textSecondary = Color(hex: 0x59687E)
            textTertiary = Color(hex: 0x8A96A8)
            accent = Color(hex: 0x0FAE86)
            accentStrong = Color(hex: 0x0A8F6E)
            accentSoft = Color(hex: 0x0FAE86).opacity(0.12)
            accentText = Color.white
            blue = Color(hex: 0x3B82F6)
            violet = Color(hex: 0x8B5CF6)
            pink = Color(hex: 0xEC4899)
            orange = Color(hex: 0xF97316)
            amber = Color(hex: 0xF59E0B)
            red = Color(hex: 0xEF4444)
            green = Color(hex: 0x22C55E)
            cyan = Color(hex: 0x06B6D4)
            track = Color(hex: 0xDFE6F0)
            selection = Color(hex: 0x0FAE86).opacity(0.10)
            shadow = Color(hex: 0x0B1B32).opacity(0.08)
            heroBase = Color(hex: 0x0E1A2B)
        }
    }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme(scheme: .dark)
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

// MARK: - Convenience helpers

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255.0,
                  green: Double((hex >> 8) & 0xFF) / 255.0,
                  blue: Double(hex & 0xFF) / 255.0,
                  opacity: 1)
    }
}

extension Font {
    static func dl(_ size: CGFloat, _ weight: Font.Weight = .regular, rounded: Bool = false) -> Font {
        .system(size: size, weight: weight, design: rounded ? .rounded : .default)
    }
}

extension View {
    /// Standard card background with hairline border and soft shadow.
    func dlCard(_ theme: Theme, radius: CGFloat = 18, fill: Color? = nil, shadow: Bool = true) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill ?? theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 1)
            )
            .shadow(color: shadow ? theme.shadow : .clear, radius: 18, x: 0, y: 8)
    }
}

/// Fits a string into a width budget without invoking layout engines. CJK
/// glyphs are roughly square, Latin glyphs noticeably narrower.
func fitText(_ text: String, maxWidth: CGFloat, fontSize: CGFloat) -> String {
    guard maxWidth > 8, !text.isEmpty else { return "" }
    let budget = maxWidth / fontSize
    var used = 0.0
    var result = ""
    var truncated = false
    for character in text {
        let scalar = character.unicodeScalars.first?.value ?? 0
        let isWide = scalar >= 0x2E80
        let width = isWide ? 1.0 : (character == " " ? 0.32 : (character.isUppercase ? 0.68 : 0.56))
        if used + width > budget {
            truncated = true
            break
        }
        used += width
        result.append(character)
    }
    if truncated {
        return result.isEmpty ? "" : result + "…"
    }
    return result
}

/// Central file/folder visual mapping used by lists, inspector and tooltips.
struct FileVisual {
    let symbol: String
    let tint: Color
    let tintRGB: RGBColor
}

enum FileVisuals {
    static func visual(for node: FileNode, theme: Theme) -> FileVisual {
        if node.isDirectory {
            if node.isPackage {
                let ext = (node.name as NSString).pathExtension.lowercased()
                if ext == "app" {
                    return FileVisual(symbol: "square.grid.2x2.fill", tint: theme.blue, tintRGB: RGBColor(0x60A5FA))
                }
                if ext == "framework" || ext == "bundle" || ext == "plugin" || ext == "kext" {
                    return FileVisual(symbol: "shippingbox.fill", tint: theme.violet, tintRGB: RGBColor(0xA78BFA))
                }
                if ext == "photoslibrary" || ext == "musiclibrary" || ext == "tvlibrary" || ext == "imovielibrary" {
                    return FileVisual(symbol: "photo.on.rectangle.angled", tint: theme.pink, tintRGB: RGBColor(0xF472B6))
                }
            }
            let rgb = Theme.category(abs(node.id) % Theme.categoryPalette.count)
            return FileVisual(symbol: "folder.fill", tint: rgb.color, tintRGB: rgb)
        }
        if node.isSymlink {
            return FileVisual(symbol: "arrow.triangle.turn.up.right.diamond.fill", tint: theme.cyan, tintRGB: RGBColor(0x22D3EE))
        }
        if node.isMountPoint {
            return FileVisual(symbol: "externaldrive.fill", tint: theme.amber, tintRGB: RGBColor(0xFBBF24))
        }
        let ns = node.name as NSString
        let ext = ns.pathExtension.lowercased()
        let lowerName = node.name.lowercased()
        if lowerName == ".ds_store" {
            return FileVisual(symbol: "gearshape.fill", tint: theme.textTertiary, tintRGB: RGBColor(0x94A3B8))
        }
        switch ext {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp", "svg", "raw", "cr2", "nef", "psd", "ai", "sketch", "fig":
            return FileVisual(symbol: "photo.fill", tint: theme.pink, tintRGB: RGBColor(0xF472B6))
        case "mp4", "mov", "mkv", "avi", "webm", "m4v", "flv":
            return FileVisual(symbol: "film.fill", tint: theme.violet, tintRGB: RGBColor(0xA78BFA))
        case "mp3", "wav", "flac", "aac", "m4a", "ogg", "aiff", "alac":
            return FileVisual(symbol: "music.note", tint: theme.orange, tintRGB: RGBColor(0xFB923C))
        case "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "zst", "tgz":
            return FileVisual(symbol: "archivebox.fill", tint: theme.amber, tintRGB: RGBColor(0xFBBF24))
        case "dmg", "iso", "img", "pkg", "mpkg":
            return FileVisual(symbol: "opticaldisc.fill", tint: theme.amber, tintRGB: RGBColor(0xFBBF24))
        case "pdf":
            return FileVisual(symbol: "doc.richtext.fill", tint: theme.red, tintRGB: RGBColor(0xFB7185))
        case "swift", "js", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "c", "cc", "cpp", "h", "hpp", "java", "kt", "json", "yml", "yaml", "toml", "xml", "html", "css", "scss", "sh", "zsh", "sql":
            return FileVisual(symbol: "chevron.left.forwardslash.chevron.right", tint: theme.cyan, tintRGB: RGBColor(0x22D3EE))
        case "txt", "md", "rtf", "doc", "docx", "pages", "key", "ppt", "pptx", "xls", "xlsx", "numbers", "csv":
            return FileVisual(symbol: "doc.text.fill", tint: theme.blue, tintRGB: RGBColor(0x60A5FA))
        case "ttf", "otf", "woff", "woff2", "ttc":
            return FileVisual(symbol: "textformat", tint: theme.green, tintRGB: RGBColor(0x4ADE80))
        case "log", "tmp", "cache", "db", "sqlite", "sqlite3", "plist", "lock":
            return FileVisual(symbol: "internaldrive.fill", tint: theme.textSecondary, tintRGB: RGBColor(0x94A3B8))
        case "exe", "msi", "bat", "cmd":
            return FileVisual(symbol: "shippingbox.fill", tint: theme.textSecondary, tintRGB: RGBColor(0x94A3B8))
        default:
            return FileVisual(symbol: "doc.fill", tint: theme.textSecondary, tintRGB: RGBColor(0x94A3B8))
        }
    }
}
