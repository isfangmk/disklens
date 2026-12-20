import SwiftUI
import DiskLensKit

struct OverviewView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let volume = model.selectedVolume {
                    HeroCard(volume: volume)
                }
                if let result = model.scanResult {
                    CoverageBanner(result: result)
                }
                quickSection
                bottomRow
            }
            .padding(.horizontal, 28)
            .padding(.top, 6)
            .padding(.bottom, 20)
            .frame(maxWidth: 1340, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Circle()
                    .fill(theme.accent)
                    .frame(width: 6, height: 6)
                    .shadow(color: theme.accent.opacity(0.8), radius: 4)
                Text("磁盘总览")
                    .font(.dl(11, .bold))
                    .tracking(1.8)
                    .foregroundColor(theme.accent)
            }
            Text("看清每一字节的去向。")
                .font(.dl(30, .bold))
                .foregroundColor(theme.textPrimary)
                .tracking(-0.3)
            Text("DiskLens 以原生速度扫描你的 Mac，把占用空间变成一眼就能读懂的图谱。")
                .font(.dl(13, .regular))
                .foregroundColor(theme.textSecondary)
        }
    }

    // MARK: Quick analysis

    private var quickSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("快速分析")
                    .font(.dl(18, .bold))
                    .foregroundColor(theme.textPrimary)
                Text("选择一个常用位置，立即开始透视")
                    .font(.dl(12, .regular))
                    .foregroundColor(theme.textTertiary)
                Spacer(minLength: 8)
                Button {
                    model.openFolderPicker()
                } label: {
                    HStack(spacing: 4) {
                        Text("选择其他文件夹").font(.dl(12, .semibold))
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    }
                    .foregroundColor(theme.accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                ForEach(model.quickLocations) { location in
                    QuickLocationCard(location: location,
                                      size: model.size(for: location),
                                      isScanning: model.isScanning && model.scanningRootPath == location.path,
                                      action: { model.scanQuickLocation(location) })
                }
            }
        }
    }

    // MARK: Bottom row

    private var bottomRow: some View {
        HStack(alignment: .top, spacing: 16) {
            RecentScansCard()
                .frame(maxWidth: .infinity)
            InsightsCard()
                .frame(width: 336)
        }
    }
}

// MARK: - Hero

struct HeroCard: View {
    let volume: VolumeInfo
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    private var slices: [HeroSlice] { model.heroSlices(for: volume) }
    private var volumeScan: ScanResult? {
        guard let result = model.scanResult, result.volumePath == volume.id else { return nil }
        return result
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 980
            let side = compact ? 150.0 : 178.0
            HStack(spacing: 16) {
                leftColumn(compact: compact)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HeroRingBlock(slices: slices, total: volume.total, used: volume.used, ringSide: side, compact: compact)
                    .fixedSize(horizontal: true, vertical: true)
            }
            .padding(.horizontal, compact ? 26 : 32)
            .padding(.vertical, compact ? 18 : 18)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: 236)
        .background(heroBackground)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.04)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(theme.isDark ? 0.45 : 0.20), radius: 26, x: 0, y: 14)
    }

    private var heroBackground: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x111D31), Color(hex: 0x0A1220), Color(hex: 0x0B1526)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { geo in
                ZStack {
                    Circle()
                        .fill(Color(hex: 0x3FD9B0).opacity(0.30))
                        .frame(width: 460, height: 460)
                        .blur(radius: 100)
                        .position(x: geo.size.width * 0.10, y: geo.size.height * 1.05)
                    Circle()
                        .fill(Color(hex: 0x4F8DFF).opacity(0.30))
                        .frame(width: 420, height: 420)
                        .blur(radius: 100)
                        .position(x: geo.size.width * 0.86, y: geo.size.height * 0.05)
                    Circle()
                        .fill(Color(hex: 0x8B5CF6).opacity(0.20))
                        .frame(width: 320, height: 320)
                        .blur(radius: 90)
                        .position(x: geo.size.width * 0.58, y: geo.size.height * 0.95)
                }
            }
            Canvas { context, size in
                var dots = Path()
                let step: CGFloat = 24
                var y: CGFloat = 12
                while y < size.height {
                    var x: CGFloat = 12
                    while x < size.width {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1.4, height: 1.4))
                        x += step
                    }
                    y += step
                }
                context.fill(dots, with: .color(.white.opacity(0.055)))
            }
        }
    }

    private func leftColumn(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Eyebrow pill
            HStack(spacing: 7) {
                ZStack {
                    Circle().fill(Color(hex: 0x7CF5D2).opacity(0.30)).frame(width: 12, height: 12)
                    Circle().fill(Color(hex: 0x7CF5D2)).frame(width: 6, height: 6)
                }
                Text("\(volume.name.uppercased()) · 实时容量")
                    .font(.dl(10.5, .bold))
                    .tracking(1.4)
                    .foregroundColor(.white.opacity(0.86))
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.13), lineWidth: 1))

            Spacer().frame(height: compact ? 10 : 11)

            headline(compact: compact)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
                .fixedSize(horizontal: false, vertical: true)

            Spacer().frame(height: 7)

            Text("已使用 \(ByteFormat.string(volume.used))，共 \(ByteFormat.string(volume.total)) · \(volume.fileSystem) · \(volume.kindLabel)")
                .font(.dl(compact ? 12.5 : 13, .regular))
                .foregroundColor(.white.opacity(0.66))
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 8)

            HStack(spacing: 10) {
                ActionButton(title: "全面扫描", symbol: "magnifyingglass", style: .primary) {
                    model.scanSelectedVolume()
                }
                ActionButton(title: "选择文件夹", symbol: "folder", style: .glass) {
                    model.openFolderPicker()
                }
            }

            Spacer(minLength: 8)

            footerLine(compact: compact)
        }
    }

    private func headline(compact: Bool) -> Text {
        let size: CGFloat = compact ? 32 : 41
        let font = Font.system(size: size, weight: .bold, design: .rounded)
        let mint = Color(hex: 0x7CF5D2)
        if volume.available == 0 {
            return Text("磁盘空间已用完").font(font).foregroundColor(.white).kerning(-0.4)
        }
        return (Text("还有 ").foregroundColor(.white)
            + Text(ByteFormat.string(volume.available)).foregroundColor(mint)
            + Text(" 可用空间").foregroundColor(.white))
            .font(font)
            .kerning(-0.4)
    }

    @ViewBuilder
    private func footerLine(compact: Bool) -> some View {
        if let scan = volumeScan {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("上次分析 \(DateFormat.relative(scan.createdAt)) · 耗时 \(DurationFormat.string(scan.scanDuration)) · 已透视 \(ByteFormat.string(scan.totalAllocated))")
                    .lineLimit(1)
            }
            .font(.dl(11, .medium))
            .foregroundColor(.white.opacity(0.50))
        } else {
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("尚未分析 · 全面扫描后可在这里看到各分类的占用明细")
                    .lineLimit(1)
            }
            .font(.dl(11, .medium))
            .foregroundColor(.white.opacity(0.45))
        }
    }
}

// MARK: - Capacity ring

struct RingArc: Identifiable {
    let id: String
    let slice: HeroSlice
    let start: Double
    let end: Double
    let rawStart: Double
    let rawEnd: Double
    let isFullCircle: Bool
}

struct HeroRingBlock: View {
    let slices: [HeroSlice]
    let total: UInt64
    let used: UInt64
    let ringSide: CGFloat
    let compact: Bool

    @State private var hoveredID: String?

    var body: some View {
        HStack(spacing: compact ? 10 : 12) {
            CapacityRingView(slices: slices, total: total, used: used, hoveredID: $hoveredID)
                .frame(width: ringSide, height: ringSide)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(slices) { slice in
                    RingLegendRow(slice: slice,
                                  total: total,
                                  isHovered: hoveredID == slice.id,
                                  compact: compact)
                        .onHover { inside in
                            if inside {
                                hoveredID = slice.id
                            } else if hoveredID == slice.id {
                                hoveredID = nil
                            }
                        }
                }
            }
            .frame(width: compact ? 142 : 172, alignment: .leading)
        }
    }
}

struct RingLegendRow: View {
    let slice: HeroSlice
    let total: UInt64
    let isHovered: Bool
    let compact: Bool

    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(slice.rgb.lightened(0.08).color)
                .frame(width: 8, height: 8)
            Text(slice.name)
                .font(.dl(compact ? 11 : 11.5, isHovered ? .semibold : .medium))
                .foregroundColor(.white.opacity(isHovered ? 1.0 : 0.76))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Text(ByteFormat.string(slice.bytes))
                .font(.system(size: compact ? 10.5 : 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.white.opacity(isHovered ? 0.92 : 0.55))
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .frame(height: compact ? 21 : 22)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.08) : Color.clear)
        )
        .contentShape(Rectangle())
    }
}

struct CapacityRingView: View {
    let slices: [HeroSlice]
    let total: UInt64
    let used: UInt64
    @Binding var hoveredID: String?

    /// Denominator for arc fractions. Normally the volume's total capacity; if
    /// the slices ever add up to more than the reported capacity (for example
    /// cloned or hard-linked files), the ring still closes at 360°.
    private var ringTotal: Double {
        let sliceBytes = slices.reduce(0.0) { $0 + Double($1.bytes) }
        return max(Double(total), sliceBytes, 1)
    }

    private var arcs: [RingArc] {
        let totalValue = ringTotal
        let count = slices.count
        let gap: Double = count > 1 ? 0.030 : 0.0
        let startAt = -Double.pi / 2
        var result: [RingArc] = []
        var cursor = 0.0
        for slice in slices {
            let fraction = Double(slice.bytes) / totalValue
            let rawStart = startAt + cursor * 2 * Double.pi
            let rawEnd = startAt + (cursor + fraction) * 2 * Double.pi
            cursor += fraction
            let start = rawStart + gap / 2
            let end = rawEnd - gap / 2
            let full = count == 1 && fraction >= 0.999
            if full || end > start + 0.002 {
                result.append(RingArc(id: slice.id, slice: slice, start: start, end: end,
                                      rawStart: rawStart, rawEnd: rawEnd, isFullCircle: full))
            }
        }
        return result
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let thickness = side * 0.094
            let radius = side / 2 - thickness / 2 - side * 0.055
            let ringArcs = arcs
            let scale = side / 204.0
            ZStack {
                Circle()
                    .strokeBorder(Color.white.opacity(0.055), lineWidth: 1)
                    .padding(side * 0.02)
                Canvas { context, _ in
                    for arc in ringArcs {
                        let isHovered = hoveredID == arc.slice.id
                        let dimmed = hoveredID != nil && !isHovered
                        let r = radius + (isHovered ? 3.5 : 0)
                        let lineWidth = thickness + (isHovered ? 3.5 : 0)
                        let base = arc.slice.rgb
                        let opacity: Double = dimmed ? 0.32 : 1.0
                        let top = base.lightened(0.18)
                        let bottom = base.darkened(0.14)
                        let shading = GraphicsContext.Shading.linearGradient(
                            Gradient(colors: [top.color(opacity), base.color(opacity), bottom.color(opacity)]),
                            startPoint: CGPoint(x: center.x - radius, y: center.y - radius),
                            endPoint: CGPoint(x: center.x + radius, y: center.y + radius)
                        )
                        if arc.isFullCircle {
                            let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                            context.stroke(Path(ellipseIn: rect), with: shading, lineWidth: lineWidth)
                        } else {
                            var path = Path()
                            path.addArc(center: center,
                                        radius: r,
                                        startAngle: .radians(arc.start),
                                        endAngle: .radians(arc.end),
                                        clockwise: false)
                            context.stroke(path, with: shading, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                        }
                    }
                }
                centerContent(scale: scale, textWidth: radius * 1.42)
                MouseArea(pointingHand: false,
                          onClick: nil,
                          onMove: { point in updateHover(point, center: center, radius: radius, thickness: thickness) },
                          onExit: { if hoveredID != nil { hoveredID = nil } })
            }
        }
    }

    private func updateHover(_ point: CGPoint, center: CGPoint, radius: CGFloat, thickness: CGFloat) {
        let dx = Double(point.x - center.x)
        let dy = Double(point.y - center.y)
        let distance = (dx * dx + dy * dy).squareRoot()
        let inner = Double(radius - thickness / 2 - 10)
        let outer = Double(radius + thickness / 2 + 10)
        guard distance >= inner, distance <= outer else {
            if hoveredID != nil { hoveredID = nil }
            return
        }
        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * Double.pi }
        // Arc angles start at -π/2 (12 o'clock) because SwiftUI measures from 3 o'clock.
        angle -= Double.pi / 2
        let hit = arcs.first(where: { angle >= $0.rawStart && angle <= $0.rawEnd })?.slice.id
        if hoveredID != hit { hoveredID = hit }
    }

    private var usedPercent: Int {
        let raw = Double(used) / Double(max(total, 1)) * 100
        return min(100, max(0, Int(raw.rounded())))
    }

    @ViewBuilder
    private func centerContent(scale: CGFloat, textWidth: CGFloat) -> some View {
        let hovered = slices.first(where: { $0.id == hoveredID })
        VStack(spacing: 1) {
            if let slice = hovered {
                Text(slice.name)
                    .font(.dl(11.5 * scale, .semibold))
                    .foregroundColor(.white.opacity(0.72))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(ByteFormat.string(slice.bytes))
                    .font(.system(size: 25 * scale, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(PercentageFormat.string(Double(slice.bytes) / ringTotal) + " 的容量")
                    .font(.dl(10.5 * scale, .medium))
                    .foregroundColor(.white.opacity(0.54))
                    .lineLimit(1)
            } else {
                Text("已用空间")
                    .font(.dl(11.5 * scale, .medium))
                    .foregroundColor(.white.opacity(0.62))
                Text("\(usedPercent)%")
                    .font(.system(size: 34 * scale, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(ByteFormat.string(used) + " 已用")
                    .font(.dl(10.5 * scale, .medium))
                    .foregroundColor(.white.opacity(0.54))
                    .lineLimit(1)
            }
        }
        .frame(width: textWidth)
    }
}

// MARK: - Quick location card

struct QuickLocationCard: View {
    let location: QuickLocation
    let size: UInt64?
    let isScanning: Bool
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 11) {
                    IconTile(symbol: location.symbol,
                             rgb: Theme.category(location.paletteIndex),
                             size: 38, corner: 11, iconScale: 0.46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(location.title)
                            .font(.dl(14.5, .semibold))
                            .foregroundColor(theme.textPrimary)
                            .lineLimit(1)
                        Text(location.descriptor)
                            .font(.dl(11.5, .regular))
                            .foregroundColor(theme.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 8)
                bottomRow
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 96)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(hovering ? theme.surfaceHover : theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(hovering ? theme.accent.opacity(0.45) : theme.border, lineWidth: 1)
            )
            .shadow(color: theme.shadow.opacity(hovering ? 1.0 : 0.55), radius: hovering ? 16 : 9, x: 0, y: hovering ? 8 : 4)
            .offset(y: hovering ? -1.5 : 0)
            .animation(.easeOut(duration: 0.16), value: hovering)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle(scale: 0.985))
        .onHover { hovering = $0 }
        .help("分析「\(location.title)」的磁盘占用")
    }

    @ViewBuilder
    private var bottomRow: some View {
        if isScanning {
            HStack(spacing: 7) {
                ProgressView().controlSize(.small).scaleEffect(0.65).frame(width: 14, height: 14)
                Text("正在扫描…")
                    .font(.dl(12.5, .semibold))
                    .foregroundColor(theme.accent)
                Spacer(minLength: 0)
            }
        } else if let size {
            HStack(alignment: .center, spacing: 7) {
                Text(ByteFormat.string(size))
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                PillLabel(text: "已分析", symbol: "checkmark", color: theme.accent)
            }
        } else {
            HStack(spacing: 5) {
                Text("立即分析")
                    .font(.dl(12.5, .semibold))
                Image(systemName: "arrow.right")
                    .font(.system(size: 9.5, weight: .bold))
                Spacer(minLength: 0)
            }
            .foregroundColor(theme.accent)
        }
    }
}

// MARK: - Recent scans

struct RecentScansCard: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("最近扫描")
                    .font(.dl(14.5, .bold))
                    .foregroundColor(theme.textPrimary)
                Spacer()
                if !model.history.isEmpty {
                    Text("点击可重新扫描")
                        .font(.dl(11, .regular))
                        .foregroundColor(theme.textTertiary)
                }
            }
            .padding(.bottom, 8)

            if model.history.isEmpty {
                emptyState
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(model.history.prefix(3).enumerated()), id: \.element.id) { index, entry in
                        RecentScanRow(entry: entry, paletteIndex: index) { model.rescanHistory(entry) }
                        if index < min(model.history.count, 3) - 1 {
                            Rectangle().fill(theme.divider).frame(height: 1).padding(.leading, 42)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(height: 208, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
        .shadow(color: theme.shadow.opacity(0.6), radius: 14, x: 0, y: 6)
    }

    private var emptyState: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(theme.surfaceSunken).frame(width: 42, height: 42)
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(theme.textTertiary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("还没有扫描记录")
                    .font(.dl(13, .semibold))
                    .foregroundColor(theme.textSecondary)
                Text("点击「全面扫描」或选择一个快速位置开始。")
                    .font(.dl(11.5, .regular))
                    .foregroundColor(theme.textTertiary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct RecentScanRow: View {
    let entry: ScanHistoryEntry
    let paletteIndex: Int
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var hovering = false

    private var displayPath: String {
        let home = NSHomeDirectory()
        if entry.path == home { return "~" }
        if entry.path.hasPrefix(home + "/") {
            return "~" + entry.path.dropFirst(home.count)
        }
        return entry.path
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                IconTile(symbol: entry.isVolume ? "internaldrive.fill" : "folder.fill",
                         rgb: Theme.category(paletteIndex + 1),
                         size: 30, corner: 9, iconScale: 0.46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.displayName)
                        .font(.dl(13, .semibold))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                    MiddleTruncatedPath(path: displayPath, fontSize: 10.5, color: theme.textTertiary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(ByteFormat.string(entry.allocatedBytes))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.textPrimary)
                    Text("\(DateFormat.relative(entry.date)) · \(DurationFormat.string(entry.duration))")
                        .font(.dl(10.5, .regular))
                        .foregroundColor(theme.textTertiary)
                        .lineLimit(1)
                }
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(theme.accent)
                    .opacity(hovering ? 1 : 0)
                    .frame(width: 18)
            }
            .padding(.horizontal, 8)
            .frame(height: 46)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hovering ? theme.surfaceHover : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("重新扫描 \(entry.path)")
    }
}

// MARK: - Insights

struct InsightItem: Identifiable {
    let id = UUID()
    let icon: String
    let rgb: RGBColor
    let title: String
    let detail: String
}

struct InsightsCard: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    private var volumeIsScanned: Bool {
        guard let volume = model.selectedVolume, let result = model.scanResult else { return false }
        return result.volumePath == volume.id && result.totalAllocated > 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.accent)
                Text("洞察")
                    .font(.dl(14.5, .bold))
                    .foregroundColor(theme.textPrimary)
                Spacer()
                Text(volumeIsScanned ? "基于本次分析" : "磁盘速览")
                    .font(.dl(11, .regular))
                    .foregroundColor(theme.textTertiary)
            }
            .padding(.bottom, 9)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(buildInsights()) { item in
                    HStack(alignment: .top, spacing: 10) {
                        IconTile(symbol: item.icon, rgb: item.rgb, size: 28, corner: 8, iconScale: 0.46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.dl(12.5, .semibold))
                                .foregroundColor(theme.textPrimary)
                                .lineLimit(1)
                            Text(item.detail)
                                .font(.dl(11, .regular))
                                .foregroundColor(theme.textSecondary)
                                .lineSpacing(1)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(16)
        .frame(height: 208, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(colors: [theme.surface, theme.surface],
                                   startPoint: .top, endPoint: .bottom)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(theme.accent.opacity(theme.isDark ? 0.10 : 0.08))
                .frame(width: 140, height: 140)
                .blur(radius: 40)
                .offset(x: 30, y: -40)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: theme.shadow.opacity(0.6), radius: 14, x: 0, y: 6)
    }

    private func buildInsights() -> [InsightItem] {
        var items: [InsightItem] = []
        if let volume = model.selectedVolume, volumeIsScanned, let result = model.scanResult {
            let children = result.root.childrenSortedBySize().filter { $0.size > 0 && !$0.isRemoved }
            if let top = children.first, result.totalAllocated > 0 {
                let share = Double(top.size) / Double(result.totalAllocated)
                items.append(InsightItem(icon: "chart.bar.fill",
                                         rgb: RGBColor(0x60A5FA),
                                         title: "最大占用：\(top.name)",
                                         detail: "占已分析空间的 \(PercentageFormat.string(share))，约 \(ByteFormat.string(top.size))。"))
            }
            if let big = model.largestFiles().first {
                let parent = big.relativeParentPath.isEmpty ? result.displayName : big.relativeParentPath
                items.append(InsightItem(icon: "doc.fill",
                                         rgb: RGBColor(0xA78BFA),
                                         title: "最大文件：\(big.name)",
                                         detail: "\(ByteFormat.string(big.size)) · 位于 \(parent)。"))
            }
            let freeShare = volume.freeFraction
            items.append(InsightItem(icon: "internaldrive.fill",
                                     rgb: RGBColor(0x5EEAD4),
                                     title: "可用空间 \(ByteFormat.string(volume.available))",
                                     detail: freeShare > 0.2
                                        ? "约占总容量的 \(PercentageFormat.string(freeShare))，空间比较充裕。"
                                        : "只占总容量的 \(PercentageFormat.string(freeShare))，建议清理大文件。"))
        } else if let volume = model.selectedVolume {
            items.append(InsightItem(icon: "chart.pie.fill",
                                     rgb: RGBColor(0x60A5FA),
                                     title: "已用 \(ByteFormat.string(volume.used))",
                                     detail: "\(volume.name) 共有 \(ByteFormat.string(volume.total))，可用 \(ByteFormat.string(volume.available))。"))
            if let big = model.largestFiles().first, let result = model.scanResult {
                let parent = big.relativeParentPath.isEmpty ? result.displayName : big.relativeParentPath
                items.append(InsightItem(icon: "doc.fill",
                                         rgb: RGBColor(0xA78BFA),
                                         title: "最大文件：\(big.name)",
                                         detail: "\(ByteFormat.string(big.size)) · 位于 \(parent)。"))
            }
            items.append(InsightItem(icon: "sparkles",
                                     rgb: RGBColor(0x5EEAD4),
                                     title: "尚未分析 \(volume.name)",
                                     detail: "全面扫描后可查看每个文件夹的占用分类与洞察。"))
        }
        return Array(items.prefix(3))
    }
}
