import ActivityKit
import SwiftUI
import WidgetKit

@main
struct RSXGaugesWidgets: WidgetBundle {
    var body: some Widget {
        GaugeLiveActivity()
        RangeWidget()
    }
}

/// Cluster-theme colors (red on black), matching the app's Drive screen.
private enum Palette {
    static let red = Color(red: 0xF2 / 255, green: 0x14 / 255, blue: 0x2E / 255)
    static let redDim = red.opacity(0.35)
    /// Alert bands: one red, dimmer than the ticks, like the tach's redline. No amber,
    /// matching the real all-red cluster; caution vs alert differ by icon, not color.
    static let redline = red.opacity(0.55)
    static let hub = Color(white: 0.08)
}

struct GaugeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GaugeActivityAttributes.self) { context in
            ActivityContentView(state: context.state)
                .activitySystemActionForegroundColor(Palette.red)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    MiniDial(dial: context.state.left, live: context.state.isLive).frame(width: 64, height: 64)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    MiniDial(dial: context.state.right, live: context.state.isLive).frame(width: 64, height: 64)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let title = context.state.alertTitle { AlertLine(title: title, level: context.state.alertLevel) }
                }
            } compactLeading: {
                CompactValue(dial: context.state.left)
            } compactTrailing: {
                CompactValue(dial: context.state.right)
            } minimal: {
                Image(systemName: context.state.alertLevel > 0 ? "exclamationmark.triangle.fill" : "gauge.with.dots.needle.67percent")
                    .foregroundStyle(Palette.red)
            }
        }
        // CarPlay (iOS 26) and the Apple Watch Smart Stack use the small family.
        .supplementalActivityFamilies([.small, .medium])
        // Draw to the tile's edges: with the default margins, CarPlay's glass shows as a
        // border around the black. Each layout keeps its own inset from the rounded corners.
        .contentMarginsDisabled()
    }
}

/// Picks the layout: small (CarPlay Dashboard) or medium (Lock Screen).
struct ActivityContentView: View {
    @Environment(\.activityFamily) private var family
    let state: GaugeActivityAttributes.ContentState

    var body: some View {
        switch family {
        // No tint on CarPlay: the system glass shows through, like the Now Playing tile.
        case .small: SmallContent(state: state).activityBackgroundTint(nil)
        default: LockScreenContent(state: state).activityBackgroundTint(.black)
        }
    }
}

/// CarPlay Dashboard: Drive's four readings on the system glass (whatever the wallpaper
/// tints it), each with a thin bar showing where it sits in its range and the redline in
/// red. White text stays sharp on the head unit's low-res screen; red is kept for the
/// redline only, since red text would vanish on a red-tinted glass.
private struct SmallContent: View {
    let state: GaugeActivityAttributes.ContentState

    /// The layout is designed at the tile's on-screen size on an 800×480 head unit. CarPlay
    /// renders the small family on a much smaller canvas and scales it up, so lay out at the
    /// design width (height follows the canvas's shape) and scale to fit whatever we get.
    private static let designWidth: CGFloat = 330
    /// The system glass behind a Live Activity is lighter than the Now Playing and
    /// navigation tiles; a faint dark layer evens it out on any wallpaper.
    private static let glassShade = 0.30

    private var cells: [GaugeActivityAttributes.Dial] { Array(([state.left, state.right] + state.extras).prefix(4)) }

    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / Self.designWidth
            let designHeight = scale > 0 ? geo.size.height / scale : 0
            layout
                .frame(width: Self.designWidth, height: designHeight)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .background(Color.black.opacity(Self.glassShade).ignoresSafeArea())
    }

    private var layout: some View {
        VStack(spacing: 4) {
            Grid(horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(Array(stride(from: 0, to: cells.count, by: 2)), id: \.self) { i in
                    GridRow {
                        BarReading(dial: cells[i], live: state.isLive)
                        if i + 1 < cells.count { BarReading(dial: cells[i + 1], live: state.isLive) }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            if let title = state.alertTitle {
                Label(title, systemImage: state.alertLevel == 2 ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
            } else if !state.isLive || state.isDemo {
                Text(state.isLive ? "Demo data" : "No data · open RSX Gauges")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        // Inset enough that the tile's rounded corners never clip a label, digit or bar.
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }
}

/// One reading on the CarPlay tile: name and value on a line, the range bar below.
private struct BarReading: View {
    let dial: GaugeActivityAttributes.Dial
    let live: Bool

    private var hasValue: Bool { live && dial.text != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                // No icon here (it would squeeze the name): the alert line below names it.
                Text(dial.name.isEmpty ? dial.label : dial.name)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(dial.level > 0 ? 1 : 0.8))
                    .lineLimit(1)
                    .layoutPriority(-1)
                Spacer(minLength: 2)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(dial.text ?? "--")
                        .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                    Text(dial.unit)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .opacity(0.8)
                }
                .foregroundStyle(.white.opacity(hasValue ? 1 : 0.45))
                .lineLimit(1)
                .fixedSize()
            }
            RangeBar(dial: dial, value: hasValue ? dial.value : nil)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(dial.name) \(dial.text ?? "no data") \(dial.unit)")
    }
}

/// Thin range bar: dark track (reads on any glass tint), red redline zones clipped to 15 %
/// of the range like the app's dials, and a white marker at the value.
private struct RangeBar: View {
    let dial: GaugeActivityAttributes.Dial
    let value: Double?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, maxRed = 0.15
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.55))
                if let r = dial.redHigh, r < dial.upper {
                    let a = dial.fraction(r)
                    Rectangle().fill(Palette.red).frame(width: w * min(1 - a, maxRed)).offset(x: w * a)
                }
                if let r = dial.redLow, r > dial.lower {
                    let b = dial.fraction(r)
                    Rectangle().fill(Palette.red).frame(width: w * min(b, maxRed)).offset(x: w * max(b - maxRed, 0))
                }
            }
            .frame(height: 4)
            .clipShape(Capsule())
            .overlay(alignment: .leading) {
                if let value {
                    Capsule().fill(.white)
                        .frame(width: 3, height: 10)
                        .shadow(color: .black.opacity(0.4), radius: 1)
                        .offset(x: min(max(w * dial.fraction(value) - 1.5, 0), w - 3))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 10)
    }
}

/// Lock Screen: dials plus their values in large digits.
private struct LockScreenContent: View {
    let state: GaugeActivityAttributes.ContentState

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                MiniDial(dial: state.left, live: state.isLive).frame(width: 74, height: 74)
                ValueStack(dial: state.left, live: state.isLive)
                Spacer(minLength: 0)
                ValueStack(dial: state.right, live: state.isLive, trailing: true)
                MiniDial(dial: state.right, live: state.isLive).frame(width: 74, height: 74)
            }
            if let title = state.alertTitle {
                AlertLine(title: title, level: state.alertLevel)
            } else {
                StatusText(state: state, size: 11)
            }
        }
        .padding(16)
        .background(Color.black.ignoresSafeArea())
    }
}

private struct ValueStack: View {
    let dial: GaugeActivityAttributes.Dial
    let live: Bool
    var trailing = false

    var body: some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 0) {
            Text(dial.label.uppercased())
                .font(.system(size: 10, weight: .semibold)).tracking(1.2)
                .foregroundStyle(Palette.red.opacity(0.8))
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(dial.text ?? "--").font(.system(size: 26, weight: .medium, design: .monospaced))
                Text(dial.unit).font(.system(size: 11))
            }
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
        }
    }

    private var color: Color {
        if !live { return Palette.redDim }
        return Palette.red
    }
}

private struct CompactValue: View {
    let dial: GaugeActivityAttributes.Dial
    var body: some View {
        Text((dial.text ?? "--") + dial.unit.prefix(2))
            .font(.system(size: 13, weight: .semibold, design: .monospaced))
            .foregroundStyle(Palette.red)
    }
}

private struct AlertLine: View {
    let title: String
    let level: Int
    var size: CGFloat = 12

    var body: some View {
        Label(title.uppercased(), systemImage: level == 2 ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
            .font(.system(size: size, weight: .bold)).tracking(1)
            .foregroundStyle(Palette.red)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

private struct StatusText: View {
    let state: GaugeActivityAttributes.ContentState
    let size: CGFloat

    var body: some View {
        Text(state.isLive ? (state.isDemo ? "DEMO DATA" : "") : "NO DATA · OPEN RSX GAUGES")
            .font(.system(size: size, weight: .semibold)).tracking(1)
            .foregroundStyle(Palette.red.opacity(state.isLive ? 0.7 : 0.35))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

/// A small cluster dial: 270° sweep from 6 o'clock clockwise to 3 o'clock (like the app's
/// Drive dials), alert bands, major ticks, needle, label and value in the lower-right gap.
/// Built from shapes (no Canvas or custom fonts) so it renders anywhere WidgetKit does.
struct MiniDial: View {
    let dial: GaugeActivityAttributes.Dial
    let live: Bool

    private static let start = 90.0, sweep = 270.0
    private func angle(_ v: Double) -> Angle { .degrees(Self.start + Self.sweep * dial.fraction(v)) }

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            let r = s / 2
            let ink = live ? Palette.red : Palette.redDim
            ZStack {
                ArcShape(start: .degrees(Self.start), end: .degrees(Self.start + Self.sweep), inset: s * 0.04)
                    .stroke(ink.opacity(0.9), lineWidth: max(1, s * 0.025))
                ForEach(bands, id: \.self) { band in
                    ArcShape(start: angle(band.lo), end: angle(band.hi), inset: s * 0.1)
                        .stroke(Palette.redline, lineWidth: s * 0.055)
                }
                ForEach(0...8, id: \.self) { i in
                    TickShape(angle: .degrees(Self.start + Self.sweep * Double(i) / 8), outer: 0.96, inner: 0.8)
                        .stroke(ink, lineWidth: max(1, s * 0.022))
                }
                if let v = dial.value {
                    NeedleShape(angle: angle(v), length: 0.82, base: s * 0.05)
                        .fill(ink)
                }
                Circle().fill(Palette.hub).overlay(Circle().stroke(Palette.redDim, lineWidth: 0.5))
                    .frame(width: s * 0.14, height: s * 0.14)
                // Label and value in the gap the sweep never crosses.
                VStack(alignment: .center, spacing: 0) {
                    Text(dial.label.uppercased())
                        .font(.system(size: s * 0.1, weight: .semibold)).tracking(0.5)
                        .foregroundStyle(ink.opacity(0.85))
                    Text(dial.text ?? "--")
                        .font(.system(size: s * 0.2, weight: .medium, design: .monospaced))
                        .foregroundStyle(valueColor)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: r * 0.78)
                .offset(x: r * 0.52, y: r * 0.45)
            }
            .frame(width: s, height: s)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(dial.label) \(dial.text ?? "no data") \(dial.unit)")
    }

    private var valueColor: Color {
        if !live { return Palette.redDim }
        return Palette.red
    }

    private struct Band: Hashable { let lo: Double; let hi: Double; let red: Bool }

    /// Same clipping as the app's dials: red bands run at most 15 % of the range from their threshold.
    private var bands: [Band] {
        let span = dial.upper - dial.lower, maxRed = span * 0.15
        var out: [Band] = []
        func add(_ a: Double, _ b: Double, _ red: Bool) {
            let lo = max(a, dial.lower), hi = min(b, dial.upper)
            if lo < hi { out.append(Band(lo: lo, hi: hi, red: red)) }
        }
        if let r = dial.redLow { add(r - maxRed, r, true) }
        if let r = dial.redHigh { add(r, r + maxRed, true) }
        return out
    }
}

nonisolated private struct ArcShape: Shape {
    let start: Angle
    let end: Angle
    let inset: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: min(rect.width, rect.height) / 2 - inset,
                 startAngle: start, endAngle: end, clockwise: false)
        return p
    }
}

nonisolated private struct TickShape: Shape {
    let angle: Angle
    let outer: CGFloat
    let inner: CGFloat
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY), r = min(rect.width, rect.height) / 2
        let a = angle.radians
        var p = Path()
        p.move(to: CGPoint(x: c.x + r * outer * cos(a), y: c.y + r * outer * sin(a)))
        p.addLine(to: CGPoint(x: c.x + r * inner * cos(a), y: c.y + r * inner * sin(a)))
        return p
    }
}

nonisolated private struct NeedleShape: Shape {
    let angle: Angle
    let length: CGFloat
    let base: CGFloat
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY), r = min(rect.width, rect.height) / 2
        let a = angle.radians, n = a + .pi / 2
        var p = Path()
        p.move(to: CGPoint(x: c.x + base / 2 * cos(n), y: c.y + base / 2 * sin(n)))
        p.addLine(to: CGPoint(x: c.x + r * length * cos(a), y: c.y + r * length * sin(a)))
        p.addLine(to: CGPoint(x: c.x - base / 2 * cos(n), y: c.y - base / 2 * sin(n)))
        p.closeSubpath()
        return p
    }
}
