import AppKit
import SwiftUI

struct GeoInfoRow: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .frame(width: 14, alignment: .center)
                .padding(.top, 1)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

final class TrackKillView: NSView {
    var onAttach: ((NSView) -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onAttach?(self) }
    }
    override func layout() {
        super.layout()
        onAttach?(self)
    }
}

struct TrackKillRepresentable: NSViewRepresentable {
    let onAttach: (NSView) -> Void
    func makeNSView(context: Context) -> TrackKillView {
        let v = TrackKillView()
        v.onAttach = onAttach
        return v
    }
    func updateNSView(_ nsView: TrackKillView, context: Context) {
        nsView.onAttach = onAttach
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TrackKillView, context: Context) -> CGSize {
        CGSize(width: proposal.width ?? 40, height: proposal.height ?? 18)
    }
}

struct ThanosDust: View {
    var seed: Int
    var start: Date
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { tl in
            let t = min(1.0, max(0.0, tl.date.timeIntervalSince(start) / 0.85))
            Canvas { ctx, size in
                var s = UInt64(UInt32(bitPattern: Int32(truncatingIfNeeded: seed))) &+ 0x9E3779B97F4A7C15
                for _ in 0..<420 {
                    s = s &* 6364136223846793005 &+ 1
                    let u1 = Double(s >> 33) / 2147483648.0
                    s = s &* 6364136223846793005 &+ 1
                    let u2 = Double(s >> 33) / 2147483648.0
                    s = s &* 6364136223846793005 &+ 1
                    let u3 = Double(s >> 33) / 2147483648.0
                    let x = CGFloat(u1) * size.width
                    let y = CGFloat(u2) * size.height
                    let dx = CGFloat(u3 - 0.2) * size.width * CGFloat(t)
                    let dy = CGFloat(u1 - 1.15) * 26 * CGFloat(t)
                    let fade = 1 - t
                    let w = 0.35 + CGFloat(u2) * 0.55
                    let rect = CGRect(x: x + dx, y: y + dy, width: w, height: w)
                    ctx.fill(Path(rect), with: .color(.primary.opacity(fade * (0.25 + u3 * 0.55))))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct ProcessKillButton: View {
    let process: ProcSample
    @ObservedObject var app: App
    let pal: Palette

    var isConfirming: Bool {
        app.confirmingKillPid == process.id
    }

    var isVanishing: Bool { app.vanish[process.id] != nil }

    var body: some View {
        HStack(spacing: 3) {
            if isVanishing {
                TimelineView(.animation(minimumInterval: 0.016, paused: false)) { tl in
                    let angle = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8 * 360
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(angle))
                        .frame(width: 14, height: 14)
                }
            } else if isConfirming {
                Text("Kill")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            } else {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, isConfirming && !isVanishing ? 7 : 0)
        .padding(.vertical, isConfirming && !isVanishing ? 2.5 : 0)
        .background(isConfirming && !isVanishing ? Color.red : Color.clear, in: Capsule())
        .background(
            TrackKillRepresentable { v in
                if isConfirming { app.activeKillButton = v }
            }
        )
        .overlay {
            if !isVanishing {
                ClickPad(action: {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                        if isConfirming {
                            app.snapKill(process)
                        } else {
                            app.confirmingKillPid = process.id
                        }
                    }
                }, onAttach: { v in
                    if isConfirming {
                        app.activeKillButton = v
                    } else if app.activeKillButton === v {
                        app.activeKillButton = nil
                    }
                })
            }
        }
    }
}

struct Card<Content: View, HeaderTrailing: View>: View {
    let title: String
    let symbol: String
    let pal: Palette
    var panel: App.Panel?
    var active: Bool
    var fillHeader = false
    var fillHeight = false
    let headerTrailing: HeaderTrailing?
    let content: Content

    init(
        _ title: String,
        _ symbol: String,
        _ pal: Palette,
        panel: App.Panel? = nil,
        active: Bool = false,
        fillHeader: Bool = false,
        fillHeight: Bool = false,
        @ViewBuilder content: () -> Content,
        @ViewBuilder headerTrailing: () -> HeaderTrailing
    ) {
        self.title = title
        self.symbol = symbol
        self.pal = pal
        self.panel = panel
        self.active = active
        self.fillHeader = fillHeader
        self.fillHeight = fillHeight
        self.content = content()
        self.headerTrailing = headerTrailing()
    }

    init(
        _ title: String,
        _ symbol: String,
        _ pal: Palette,
        panel: App.Panel? = nil,
        active: Bool = false,
        fillHeight: Bool = false,
        @ViewBuilder content: () -> Content
    ) where HeaderTrailing == EmptyView {
        self.title = title
        self.symbol = symbol
        self.pal = pal
        self.panel = panel
        self.active = active
        self.fillHeight = fillHeight
        self.content = content()
        self.headerTrailing = nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Label(title, systemImage: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
                    .textCase(.uppercase)
                    .tracking(0.3)
                    .fixedSize()
                if let headerTrailing {
                    if fillHeader {
                        headerTrailing
                    } else {
                        Spacer()
                        headerTrailing
                    }
                }
            }
            content
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: fillHeight ? .topLeading : .leading)
        .background(active ? pal.cardHover : pal.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            if let panel {
                ScreenFrame(id: panel)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct AnimatingIntText: View, Animatable {
    var value: Double
    var font: Font
    var color: Color

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text("\(Int(round(value)))")
            .font(font)
            .foregroundStyle(color)
    }
}

struct AnimatingPctText: View, Animatable {
    var value: Double
    var font: Font
    var color: Color

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(String(format: "%.1f %%", value * 100))
            .font(font)
            .foregroundStyle(color)
    }
}

struct AnimatingBytesGBText: View, Animatable {
    var bytes: Double
    var font: Font
    var color: Color

    var animatableData: Double {
        get { bytes }
        set { bytes = newValue }
    }

    var body: some View {
        Text(bytesGB(UInt64(max(0, bytes))))
            .font(font)
            .foregroundStyle(color)
    }
}

struct AnimatingPct1Text: View, Animatable {
    var value: Double
    var font: Font
    var color: Color

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(pct1(value))
            .font(font)
            .foregroundStyle(color)
    }
}

struct AnimatingGBText: View, Animatable {
    var bytes: Double
    var font: Font
    var color: Color

    var animatableData: Double {
        get { bytes }
        set { bytes = newValue }
    }

    var body: some View {
        Text(bytesGB(UInt64(max(0, bytes))))
            .font(font)
            .foregroundStyle(color)
    }
}

struct CoreGaugeCell: View {
    let core: CoreSample
    let accent: Color
    let track: Color

    var shortName: String {
        if core.name.hasPrefix("Performance Core #") {
            return "P" + core.name.replacingOccurrences(of: "Performance Core #", with: "")
        } else if core.name.hasPrefix("Efficiency Core #") {
            return "E" + core.name.replacingOccurrences(of: "Efficiency Core #", with: "")
        } else if core.name.hasPrefix("Core #") {
            return core.name.replacingOccurrences(of: "Core #", with: "")
        }
        return "\(core.id + 1)"
    }

    var body: some View {
        VStack(spacing: 2.5) {
            ZStack {
                Circle()
                    .stroke(track, lineWidth: 2.8)
                Circle()
                    .trim(from: 0, to: CGFloat(min(1, max(0.001, core.usage))))
                    .stroke(accent, style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(Prefs.shared.animations ? .spring(response: 0.18, dampingFraction: 0.85) : nil, value: core.usage)

                AnimatingIntText(
                    value: core.usage * 100,
                    font: .system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit(),
                    color: .primary
                )
                .animation(Prefs.shared.animations ? .spring(response: 0.18, dampingFraction: 0.85) : nil, value: core.usage)
            }
            .frame(width: 32, height: 32)

            Text(shortName)
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .help("\(core.name): \(Int(round(core.usage * 100)))%")
    }
}

struct MetricRow: View {
    let title: String
    let value: String
    let frac: Double
    let pal: Palette
    init(_ title: String, _ value: String, _ frac: Double, _ pal: Palette) {
        self.title = title; self.value = value; self.frac = frac; self.pal = pal
    }
    var body: some View {
        HStack {
            Text(title).font(Palette.body)
            Spacer()
            Text(value).font(Palette.body.monospacedDigit()).foregroundStyle(.secondary)
            Bar(frac, pal.accent, pal.track).frame(width: 52)
        }
    }
}

struct Bar: View {
    let frac: Double
    let fill: Color
    let track: Color
    var charging: Bool = false
    init(_ frac: Double, _ fill: Color, _ track: Color, charging: Bool = false) {
        self.frac = frac; self.fill = fill; self.track = track; self.charging = charging
    }
    var body: some View {
        let shimmer = charging && frac < 0.99 && Prefs.shared.animations
        GeometryReader { g in
            let filled = max(0, g.size.width * CGFloat(min(1, max(0, frac))))
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(fill).frame(width: filled)
                    .animation(Prefs.shared.animations ? .spring(response: 0.18, dampingFraction: 0.85) : nil, value: filled)
                if shimmer && filled > 0 {
                    TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: false)) { tl in
                        let p = CGFloat(tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.2) / 2.2)
                        let stops: [Gradient.Stop] = (0...4).map { i in
                            let u = CGFloat(i) / 4
                            let s = 0.5 + 0.5 * sin((u * 0.6 - p) * 2 * CGFloat.pi)
                            return .init(color: Color.white.opacity(0.08 + 0.22 * s), location: u)
                        }
                        Capsule()
                            .fill(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
                            .frame(width: filled)
                            .blendMode(.plusLighter)
                    }
                }
            }
        }
        .frame(height: 4)
    }
}

struct Palette {
    let scheme: ColorScheme
    let prefs: Prefs
    var accent: Color {
        prefs.swiftColor("accent", fallback: NSColor(srgbRed: 0.04, green: 0.48, blue: 1, alpha: 1))
    }
    var card: Color {
        prefs.swiftColor("card", fallback: scheme == .dark
            ? NSColor.white.withAlphaComponent(0.10)
            : NSColor.white.withAlphaComponent(0.62))
    }
    var cardHover: Color {
        prefs.swiftColor("hover", fallback: scheme == .dark
            ? NSColor.white.withAlphaComponent(0.20)
            : NSColor(srgbRed: 0.88, green: 0.93, blue: 1, alpha: 1))
    }
    var track: Color {
        prefs.swiftColor("track", fallback: scheme == .dark
            ? NSColor.white.withAlphaComponent(0.12)
            : NSColor.black.withAlphaComponent(0.08))
    }
    var green: Color {
        prefs.swiftColor("green", fallback: NSColor(srgbRed: 0.40, green: 0.78, blue: 0.35, alpha: 1))
    }
    var anim: Animation? {
        prefs.animations ? .spring(response: 0.18, dampingFraction: 0.85) : nil
    }
    var snappyAnim: Animation? {
        prefs.animations ? .snappy(duration: 0.20, extraBounce: 0.05) : nil
    }
    static let body = Font.system(size: 12)
    static let tiny = Font.system(size: 10)
}

private let pctFormatter: NumberFormatter = {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.maximumFractionDigits = 0
    return f
}()
private let pct1Formatter: NumberFormatter = {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.minimumFractionDigits = 1
    f.maximumFractionDigits = 1
    return f
}()
private let gbFormatter: NumberFormatter = {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.minimumFractionDigits = 2
    f.maximumFractionDigits = 2
    return f
}()

func chargeColor(_ v: Double) -> Color {
    let clamped = min(1.0, max(0.0, v))
    if clamped < 0.20 {
        return Color(red: 0.95, green: 0.24, blue: 0.24)
    } else if clamped < 0.50 {
        let t = (clamped - 0.20) / 0.30
        return Color(red: 0.95, green: 0.24 + 0.56 * t, blue: 0.20)
    } else {
        let t = (clamped - 0.50) / 0.50
        return Color(red: 0.95 * (1.0 - t) + 0.22 * t, green: 0.80 + (0.78 - 0.80) * t, blue: 0.20 * (1.0 - t) + 0.40 * t)
    }
}

func formatMinutes(_ m: Int) -> String {
    if m <= 0 { return "Calculating…" }
    let h = m / 60
    let mins = m % 60
    if h > 0 {
        return String(format: "%dh %02dm", h, mins)
    }
    return String(format: "%dm", mins)
}

func pct(_ v: Double) -> String {
    "\(Int((min(1, max(0, v)) * 100).rounded()))%"
}

func pct0(_ v: Double) -> String {
    (pctFormatter.string(from: NSNumber(value: (v * 100).rounded())) ?? "0") + " %"
}
func pct1(_ v: Double) -> String {
    (pct1Formatter.string(from: NSNumber(value: v * 100)) ?? "0.0") + " %"
}
func bytesGB(_ b: UInt64, giB: Bool = true) -> String {
    let gb = Double(b) / (giB ? 1_073_741_824.0 : 1_000_000_000.0)
    return (gbFormatter.string(from: NSNumber(value: gb)) ?? "0") + " GB"
}
func rate(_ bps: Double) -> String {
    let v = max(bps, 0)
    if v < 1024 { return String(format: "%.0f B/s", v) }
    if v < 1024 * 1024 {
        let kb = v / 1024
        return String(format: kb >= 10 ? "%.0f KB/s" : "%.1f KB/s", kb)
    }
    let mb = v / (1024 * 1024)
    if mb < 1024 { return String(format: mb >= 10 ? "%.0f MB/s" : "%.1f MB/s", mb) }
    return String(format: "%.1f GB/s", mb / 1024)
}
private func shortRate(_ bps: Double) -> String {
    if bps < 1024 { return String(format: "%.0fB", max(bps, 0)) }
    if bps < 1024 * 1024 { return String(format: "%.0fK", bps / 1024) }
    return String(format: "%.1fM", bps / (1024 * 1024))
}

func watts(_ w: Double) -> String {
    if w < 1 { return String(format: "%.0f mW", w * 1000) }
    return String(format: "%.2f W", w)
}
