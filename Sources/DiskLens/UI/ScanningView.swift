import SwiftUI
import DiskLensKit

struct ScanningView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    @State private var rotating = false
    @State private var counterRotating = false
    @State private var breathing = false

    var body: some View {
        let progress = model.progress
        GeometryReader { geo in
            VStack(spacing: 0) {
                Group {
                    Spacer(minLength: 8)
                    radar(progress: progress)
                        .frame(width: 244, height: 244)
                    Spacer().frame(height: 24)
                    Text("正在透视「\(model.scanningDisplayName)」")
                        .font(.dl(26, .bold))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer().frame(height: 7)
                    HStack(spacing: 7) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(theme.textTertiary)
                        Text(model.scanningRootPath)
                            .font(.dl(12.5, .regular))
                            .foregroundColor(theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: 620)
                }
                Group {
                    Spacer().frame(height: 24)
                    statRow(progress: progress)
                    Spacer().frame(height: 18)
                    currentPath(progress: progress)
                }
                Group {
                    Spacer().frame(height: 22)
                    ActionButton(title: "取消扫描", symbol: "stop.fill", style: .secondary) {
                        model.cancelScan()
                    }
                    Spacer().frame(height: 12)
                    Text("多线程并行扫描 · 文件数据只留在本机")
                        .font(.dl(11, .regular))
                        .foregroundColor(theme.textTertiary)
                    Spacer(minLength: 12)
                }
            }
            .padding(.horizontal, 32)
            .frame(width: geo.size.width, height: geo.size.height)
            .background(
                RadialGradient(colors: [theme.accent.opacity(theme.isDark ? 0.07 : 0.06), Color.clear],
                               center: .center, startRadius: 10, endRadius: 520)
            )
        }
        .onAppear {
            withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                rotating = true
            }
            withAnimation(.linear(duration: 2.2).repeatForever(autoreverses: false)) {
                counterRotating = true
            }
            withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) {
                breathing = true
            }
        }
    }

    // MARK: Radar

    private func radar(progress: ScanProgress?) -> some View {
        ZStack {
            Circle()
                .fill(theme.accent.opacity(theme.isDark ? 0.10 : 0.08))
                .frame(width: 150, height: 150)
                .blur(radius: 26)
                .scaleEffect(breathing ? 1.08 : 0.94)

            Circle()
                .strokeBorder(theme.border, lineWidth: 1)
                .frame(width: 244, height: 244)
            Circle()
                .strokeBorder(theme.border.opacity(0.6), lineWidth: 1)
                .frame(width: 204, height: 204)
            Circle()
                .fill(theme.surface)
                .frame(width: 168, height: 168)
                .overlay(Circle().strokeBorder(theme.border, lineWidth: 1))
                .shadow(color: theme.shadow, radius: 22, x: 0, y: 10)

            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for i in 0..<36 {
                    let angle = Double(i) * (2 * Double.pi / 36)
                    let inner = 110.0
                    let outer = i % 3 == 0 ? 118.0 : 114.0
                    var tick = Path()
                    tick.move(to: CGPoint(x: center.x + inner * sin(angle), y: center.y - inner * cos(angle)))
                    tick.addLine(to: CGPoint(x: center.x + outer * sin(angle), y: center.y - outer * cos(angle)))
                    context.stroke(tick, with: .color(theme.textTertiary.opacity(i % 3 == 0 ? 0.5 : 0.25)), lineWidth: 1.2)
                }
            }

            // Primary sweep comet
            Circle()
                .trim(from: 0.0, to: 0.26)
                .stroke(
                    AngularGradient(gradient: Gradient(colors: [theme.accent.opacity(0.0), theme.accent.opacity(0.15), theme.accent]),
                                    center: .center,
                                    startAngle: .degrees(0),
                                    endAngle: .degrees(360 * 0.26)),
                    style: StrokeStyle(lineWidth: 9, lineCap: .round)
                )
                .frame(width: 224, height: 224)
                .rotationEffect(.degrees(rotating ? 360 : 0))

            // Counter rotating blue arc
            Circle()
                .trim(from: 0.0, to: 0.11)
                .stroke(
                    AngularGradient(gradient: Gradient(colors: [theme.blue.opacity(0.0), theme.blue.opacity(0.9)]),
                                    center: .center,
                                    startAngle: .degrees(0),
                                    endAngle: .degrees(360 * 0.11)),
                    style: StrokeStyle(lineWidth: 5, lineCap: .round)
                )
                .frame(width: 200, height: 200)
                .rotationEffect(.degrees(counterRotating ? -360 : 0))

            // Center readout
            VStack(spacing: 2) {
                Text(progress.map { ByteFormat.string($0.allocatedBytes) } ?? "0 B")
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                Text("已发现")
                    .font(.dl(11, .medium))
                    .foregroundColor(theme.textTertiary)
            }
            .frame(width: 140)
        }
    }

    // MARK: Stats

    private func statRow(progress: ScanProgress?) -> some View {
        HStack(spacing: 10) {
            ScanStatCell(symbol: "doc.fill", rgb: RGBColor(0x60A5FA), label: "文件",
                         value: CountFormat.string(Int(progress?.filesSeen ?? 0)))
            ScanStatCell(symbol: "folder.fill", rgb: RGBColor(0xFBBF24), label: "文件夹",
                         value: CountFormat.string(Int(progress?.dirsSeen ?? 0)))
            ScanStatCell(symbol: "internaldrive.fill", rgb: RGBColor(0x5EEAD4), label: "已发现大小",
                         value: ByteFormat.string(progress?.allocatedBytes ?? 0))
            ScanStatCell(symbol: "clock.fill", rgb: RGBColor(0xA78BFA), label: "已用时",
                         value: DurationFormat.string(progress?.elapsed ?? 0))
            ScanStatCell(symbol: "eye.slash.fill", rgb: RGBColor(0x94A3B8), label: "跳过",
                         value: CountFormat.string(Int(progress?.skipped ?? 0)))
        }
        .frame(maxWidth: 760)
    }

    @ViewBuilder
    private func currentPath(progress: ScanProgress?) -> some View {
        let path = progress?.currentPath ?? ""
        HStack(spacing: 9) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(theme.accent)
                        .frame(width: 4, height: 4)
                        .opacity(breathing ? 1.0 : 0.3)
                        .animation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true).delay(Double(index) * 0.18), value: breathing)
                }
            }
            Text(path.isEmpty ? "正在准备扫描…" : path)
                .font(.dl(11.5, .regular))
                .foregroundColor(theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .frame(height: 34)
        .frame(maxWidth: 700)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.surfaceSunken)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }
}

struct ScanStatCell: View {
    let symbol: String
    let rgb: RGBColor
    let label: String
    let value: String

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(rgb.lightened(0.08).color)
                Text(label)
                    .font(.dl(10.5, .semibold))
                    .foregroundColor(theme.textTertiary)
            }
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }
}
