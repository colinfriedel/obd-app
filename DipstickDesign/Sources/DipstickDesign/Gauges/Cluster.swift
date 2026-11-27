//
//  Cluster.swift
//  DipstickDesign
//
//  The "Cluster" theme: red-on-black dials that echo the 2002-04 RSX instrument
//  cluster without copying its artwork (no logos, no traced faces).

import SwiftUI

/// Tokens for the Cluster theme (spec 5.5).
///
/// `red` was sampled from two night photos of the car (unclipped lit pixels averaged
/// #E80E22 and #F00B3E). Both were angled phone shots with blown highlights, so treat
/// it as provisional until it's resampled from a straight-on daytime photo.
public enum ClusterTheme {
    public static let red = Color(light: 0xB80D22, dark: 0xF2142E)
    public static let ground = Color(light: 0xF4F4F4, dark: 0x000000)
    public static let hub = Color(light: 0xD6D6D6, dark: 0x141414)
    /// Indicator green (turn signals, cruise lamp): used for "connected".
    public static let green = Color(light: 0x168A30, dark: 0x3DDC57)
    public static let amber = Theme.amber
    /// Inactive ticks (no data or stale).
    public static let redDimOpacity = 0.35
    public static var redDim: Color { red.opacity(redDimOpacity) }
    /// Alert bands on the dials, like the tach's printed 7-8 redline: one red, a little
    /// dimmer than the lit ticks so the needle and numerals stay the brightest things.
    /// No amber anywhere on the Cluster dials, matching the real (all-red) cluster.
    public static var redline: Color { red.opacity(0.55) }
    /// LCD ghost segments behind digits.
    public static var redGhost: Color { red.opacity(0.13) }

    /// Dial geometry measured from the photos: 0 at 6 o'clock, sweeping 270° clockwise to 3 o'clock.
    /// Angles are SwiftUI angles (0° = 3 o'clock, clockwise positive).
    public static let startAngle = 90.0
    public static let sweep = 270.0
}

private struct ClusterGlow: ViewModifier {
    let enabled: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if enabled && colorScheme == .dark {
            content.shadow(color: ClusterTheme.red.opacity(0.35), radius: 2.5)
        } else {
            content
        }
    }
}

extension View {
    /// The subtle backlight bloom (Cluster theme only, dark mode only, behind the Glow toggle).
    public func clusterGlow(_ enabled: Bool) -> some View { modifier(ClusterGlow(enabled: enabled)) }
}

private func point(_ center: CGPoint, _ radius: CGFloat, _ degrees: Double) -> CGPoint {
    let r = degrees * .pi / 180
    return CGPoint(x: center.x + radius * cos(r), y: center.y + radius * sin(r))
}

// MARK: - Big dial

/// A round dial in the style of the RSX cluster: thin outer ring, fine minor ticks,
/// long majors with numerals inside, thick zone arcs for alert bands, a tapered needle
/// with a dark hub, and a digital readout in the face.
public struct ClusterDial: View {
    let value: Double?
    let range: ClosedRange<Double>
    let majorStep: Double
    let minorTicksPerMajor: Int
    let numeral: (Double) -> String
    let label: String
    let caption: String
    let readoutText: String?
    let readoutUnit: String
    var zones: GaugeZones
    var size: CGFloat
    var glow: Bool
    var isStale: Bool
    /// When set, the needle points at this fraction of the sweep (0 = rest) instead of the value.
    /// Used for the startup animation: needles start at rest, then rise to their readings.
    var needleFraction: Double?
    let accessibilityText: String

    /// - Parameters:
    ///   - majorStep: value between numerals (e.g. 20 for a 100-260 °F dial labelled 10-26).
    ///   - numeral: text for each major value (e.g. `{ String(Int($0 / 10)) }`).
    ///   - caption: the multiplier line, like the tach's "x1000 r/min" (e.g. "×10 °F").
    public init(value: Double?, range: ClosedRange<Double>, majorStep: Double, minorTicksPerMajor: Int = 4,
                numeral: @escaping (Double) -> String, label: String, caption: String,
                readoutText: String?, readoutUnit: String, zones: GaugeZones = .none, size: CGFloat = 170,
                glow: Bool = false, isStale: Bool = false, needleFraction: Double? = nil, accessibilityText: String) {
        self.value = value
        self.range = range
        self.majorStep = majorStep
        self.minorTicksPerMajor = minorTicksPerMajor
        self.numeral = numeral
        self.label = label
        self.caption = caption
        self.readoutText = readoutText
        self.readoutUnit = readoutUnit
        self.zones = zones
        self.size = size
        self.glow = glow
        self.isStale = isStale
        self.needleFraction = needleFraction
        self.accessibilityText = accessibilityText
    }

    private func angle(for v: Double) -> Double {
        let span = range.upperBound - range.lowerBound
        let f = span > 0 ? min(max((v - range.lowerBound) / span, 0), 1) : 0
        return ClusterTheme.startAngle + ClusterTheme.sweep * f
    }

    private var needleAngle: Double {
        if let f = needleFraction { return ClusterTheme.startAngle + ClusterTheme.sweep * min(max(f, 0), 1) }
        return value.map { angle(for: $0) } ?? ClusterTheme.startAngle
    }

    public var body: some View {
        let live = value != nil && !isStale
        ZStack {
            Canvas { ctx, canvasSize in
                draw(in: &ctx, size: canvasSize, live: live)
            }
            .clusterGlow(glow && live)

            if value != nil || needleFraction != nil {
                ClusterNeedle(baseWidth: size * 0.026, tipWidth: size * 0.006, length: size / 2 * 0.86)
                    .fill(live ? ClusterTheme.red : ClusterTheme.redDim)
                    .rotationEffect(.degrees(needleAngle))
                    .animation(.spring(response: 0.25, dampingFraction: 0.82), value: value)
                    .clusterGlow(glow && live)
            }
            Circle()
                .fill(ClusterTheme.hub)
                .overlay(Circle().strokeBorder(ClusterTheme.redDim, lineWidth: 1))
                .frame(width: size * 0.11, height: size * 0.11)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText + (isStale ? ", stale" : ""))
    }

    private func draw(in ctx: inout GraphicsContext, size canvasSize: CGSize, live: Bool) {
        let s = min(canvasSize.width, canvasSize.height)
        let c = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let R = s / 2
        let red = ClusterTheme.red
        let tickColor = live ? red : ClusterTheme.redDim

        // Outer ring.
        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - R + 1, y: c.y - R + 1, width: 2 * R - 2, height: 2 * R - 2)),
                   with: .color(red.opacity(live ? 0.9 : 0.4)), lineWidth: max(1, s * 0.008))

        // Redline bands (alert thresholds only; caution has no band, like the real cluster).
        for (band, level) in zones.bands(in: range, redSpan: 0.15) where level == .alert {
            var arc = Path()
            arc.addArc(center: c, radius: R * 0.89, startAngle: .degrees(angle(for: band.lowerBound)),
                       endAngle: .degrees(angle(for: band.upperBound)), clockwise: false)
            ctx.stroke(arc, with: .color(ClusterTheme.redline),
                       style: StrokeStyle(lineWidth: s * 0.04, lineCap: .butt))
        }

        // Ticks.
        let span = range.upperBound - range.lowerBound
        let majors = Int((span / majorStep).rounded())
        let totalMinor = majors * minorTicksPerMajor
        for i in 0...max(totalMinor, 0) {
            let v = range.lowerBound + span * Double(i) / Double(max(totalMinor, 1))
            let a = angle(for: v)
            let isMajor = i % minorTicksPerMajor == 0
            let inner = isMajor ? R * 0.80 : R * 0.87
            var tick = Path()
            tick.move(to: point(c, R * 0.94, a))
            tick.addLine(to: point(c, inner, a))
            ctx.stroke(tick, with: .color(tickColor), lineWidth: isMajor ? max(1.5, s * 0.014) : max(0.75, s * 0.006))
        }

        // Numerals inside the majors (Chakra Petch: squarish, slightly wide, like the factory dials).
        // Three-digit numerals (e.g. 100-260 °F) get a smaller size and sit a little further in.
        let labels = (0...max(majors, 0)).map { range.lowerBound + majorStep * Double($0) }
        let longest = labels.map { numeral($0).count }.max() ?? 1
        let numeralSize = longest >= 3 ? s * 0.085 : s * 0.105
        let numeralRadius = longest >= 3 ? R * 0.6 : R * 0.64
        for v in labels {
            let text = Text(numeral(v))
                .font(.custom("ChakraPetch-SemiBold", size: numeralSize))
                .foregroundColor(tickColor)
            ctx.draw(text, at: point(c, numeralRadius, angle(for: v)))
        }

        // Multiplier caption in the upper face, like the tach's "x1000 r/min".
        ctx.draw(Text(caption)
            .font(.custom("ChakraPetch-Medium", size: s * 0.055))
            .foregroundColor(red.opacity(live ? 0.75 : 0.4)),
                 at: CGPoint(x: c.x, y: c.y - R * 0.3))

        // Label and digital readout sit in the lower-right gap that the 270° sweep
        // (6 o'clock round to 3 o'clock) never crosses, so the needle can't cover them.
        let gap = CGPoint(x: c.x + R * 0.42, y: c.y + R * 0.2)
        ctx.draw(Text(label.uppercased())
            .font(.custom("ChakraPetch-SemiBold", size: s * 0.052))
            .tracking(1.2)
            .foregroundColor(red.opacity(live ? 0.85 : 0.45)),
                 at: gap)

        let digits = Text(readoutText ?? "--")
            .font(.custom("ShareTechMono-Regular", size: s * 0.13))
            .foregroundColor(live ? red : ClusterTheme.redDim)
        let unit = Text(" " + readoutUnit)
            .font(.custom("ChakraPetch-Medium", size: s * 0.055))
            .foregroundColor(red.opacity(live ? 0.8 : 0.4))
        ctx.draw(digits + unit, at: CGPoint(x: gap.x, y: gap.y + R * 0.22))
        if isStale && value != nil {
            ctx.draw(Text("STALE")
                .font(.custom("ChakraPetch-SemiBold", size: s * 0.045))
                .tracking(1.5)
                .foregroundColor(red.opacity(0.7)),
                     at: CGPoint(x: gap.x, y: gap.y + R * 0.42))
        }
    }
}

/// A thin needle tapering toward the tip, drawn pointing at 3 o'clock from the center.
/// No counterweight tail.
nonisolated struct ClusterNeedle: Shape {
    let baseWidth: CGFloat
    let tipWidth: CGFloat
    let length: CGFloat

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y - baseWidth / 2))
        p.addLine(to: CGPoint(x: c.x + length, y: c.y - tipWidth / 2))
        p.addLine(to: CGPoint(x: c.x + length, y: c.y + tipWidth / 2))
        p.addLine(to: CGPoint(x: c.x, y: c.y + baseWidth / 2))
        p.closeSubpath()
        return p
    }
}

// MARK: - Small quarter-arc gauge

/// The small gauges low in the cluster (temperature C-H on the left, fuel E-F on the right):
/// a quarter arc with end labels, an icon and a needle, plus a digital value underneath.
public struct ClusterMiniGauge: View {
    public enum Side: Sendable { case left, right }

    let value: Double?
    let range: ClosedRange<Double>
    let lowLabel: String
    let highLabel: String
    let icon: String
    let side: Side
    let label: String
    let readoutText: String?
    let readoutUnit: String
    var zones: GaugeZones
    var width: CGFloat
    var glow: Bool
    var isStale: Bool
    let accessibilityText: String

    public init(value: Double?, range: ClosedRange<Double>, lowLabel: String, highLabel: String, icon: String,
                side: Side, label: String, readoutText: String?, readoutUnit: String, zones: GaugeZones = .none,
                width: CGFloat = 130, glow: Bool = false, isStale: Bool = false, accessibilityText: String) {
        self.value = value
        self.range = range
        self.lowLabel = lowLabel
        self.highLabel = highLabel
        self.icon = icon
        self.side = side
        self.label = label
        self.readoutText = readoutText
        self.readoutUnit = readoutUnit
        self.zones = zones
        self.width = width
        self.glow = glow
        self.isStale = isStale
        self.accessibilityText = accessibilityText
    }

    private func fraction(_ v: Double) -> Double {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? min(max((v - range.lowerBound) / span, 0), 1) : 0
    }

    /// Left: pivot bottom-right, arc from 9 o'clock (low) up to 12 (high).
    /// Right: mirrored, pivot bottom-left, arc from 3 o'clock (low) up to 12.
    private func angle(_ f: Double) -> Double { side == .left ? 180 + 90 * f : 360 - 90 * f }

    public var body: some View {
        let live = value != nil && !isStale
        let height = width * 0.62
        VStack(alignment: side == .left ? .leading : .trailing, spacing: 2) {
            Canvas { ctx, size in
                draw(in: &ctx, size: size, live: live)
            }
            .frame(width: width, height: height)
            .overlay(alignment: side == .left ? .topLeading : .topTrailing) {
                Image(systemName: icon)
                    .font(.system(size: width * 0.11, weight: .semibold))
                    .foregroundStyle(live ? ClusterTheme.red : ClusterTheme.redDim)
                    .offset(x: side == .left ? width * 0.6 : -width * 0.6, y: height * 0.4)
            }
            .clusterGlow(glow && live)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(label.uppercased())
                    .font(.dipstick(9, .semibold, relativeTo: .caption2))
                    .tracking(1.2)
                    .foregroundStyle(ClusterTheme.red.opacity(live ? 0.75 : 0.4))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                ClusterReadout(text: readoutText, digits: 4, size: 20, isLive: live, glow: glow)
                    .layoutPriority(1)
                Text(readoutUnit)
                    .font(.dipstick(10, relativeTo: .caption2))
                    .foregroundStyle(ClusterTheme.red.opacity(live ? 0.8 : 0.4))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText + (isStale ? ", stale" : ""))
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize, live: Bool) {
        let red = ClusterTheme.red
        let color = live ? red : ClusterTheme.redDim
        let pivot = CGPoint(x: side == .left ? size.width * 0.86 : size.width * 0.14, y: size.height * 0.92)
        let r = min(size.width * 0.7, size.height * 0.84)

        // Redline bands (alert thresholds only).
        for (band, level) in zones.bands(in: range, redSpan: 0.15) where level == .alert {
            var arc = Path()
            let a0 = angle(fraction(band.lowerBound)), a1 = angle(fraction(band.upperBound))
            arc.addArc(center: pivot, radius: r * 0.92, startAngle: .degrees(min(a0, a1)),
                       endAngle: .degrees(max(a0, a1)), clockwise: false)
            ctx.stroke(arc, with: .color(ClusterTheme.redline), lineWidth: r * 0.08)
        }

        // Arc line and ticks.
        var arc = Path()
        arc.addArc(center: pivot, radius: r, startAngle: .degrees(min(angle(0), angle(1))),
                   endAngle: .degrees(max(angle(0), angle(1))), clockwise: false)
        ctx.stroke(arc, with: .color(color), lineWidth: max(1.5, r * 0.035))
        for i in 0...4 {
            let a = angle(Double(i) / 4)
            let major = i == 0 || i == 4 || i == 2
            var tick = Path()
            tick.move(to: point(pivot, r, a))
            tick.addLine(to: point(pivot, r * (major ? 0.8 : 0.88), a))
            ctx.stroke(tick, with: .color(color), lineWidth: major ? max(1.5, r * 0.04) : max(1, r * 0.025))
        }

        // End labels: low just past the bottom end, high just past the top end.
        let font = Font.custom("ChakraPetch-SemiBold", size: r * 0.2)
        let lowAt = point(pivot, r * 1.0, angle(0))
        ctx.draw(Text(lowLabel).font(font).foregroundColor(color),
                 at: CGPoint(x: lowAt.x + (side == .left ? -r * 0.08 : r * 0.08), y: lowAt.y - r * 0.04),
                 anchor: side == .left ? .trailing : .leading)
        let highAt = point(pivot, r, angle(1))
        ctx.draw(Text(highLabel).font(font).foregroundColor(color),
                 at: CGPoint(x: highAt.x + (side == .left ? r * 0.1 : -r * 0.1), y: highAt.y),
                 anchor: side == .left ? .leading : .trailing)

        // Needle and hub.
        if let value {
            let a = angle(fraction(value))
            var needle = Path()
            let tip = point(pivot, r * 0.92, a)
            let n = point(pivot, r * 0.035, a + 90), m = point(pivot, r * 0.035, a - 90)
            needle.move(to: n)
            needle.addLine(to: tip)
            needle.addLine(to: m)
            needle.closeSubpath()
            ctx.fill(needle, with: .color(color))
        }
        let hub = r * 0.11
        ctx.fill(Path(ellipseIn: CGRect(x: pivot.x - hub, y: pivot.y - hub, width: hub * 2, height: hub * 2)),
                 with: .color(ClusterTheme.hub))
        ctx.stroke(Path(ellipseIn: CGRect(x: pivot.x - hub, y: pivot.y - hub, width: hub * 2, height: hub * 2)),
                   with: .color(ClusterTheme.redDim), lineWidth: 1)
    }
}

// MARK: - LCD readout

/// Red seven-segment-style digits with faint "8" ghosts behind, like the cluster's odometer LCD.
public struct ClusterReadout: View {
    let text: String?
    var digits: Int
    var size: CGFloat
    var isLive: Bool
    var glow: Bool

    public init(text: String?, digits: Int = 4, size: CGFloat = 22, isLive: Bool = true, glow: Bool = false) {
        self.text = text
        self.digits = digits
        self.size = size
        self.isLive = isLive
        self.glow = glow
    }

    public var body: some View {
        let shown = text ?? "--"
        // Same shape as the real text (digits and signs become 8, the decimal point stays),
        // padded on the left to `digits` cells, so ghosts line up behind every character.
        let cells = shown.filter { $0 != "." }.count
        let ghost = String(repeating: "8", count: max(0, digits - cells))
            + String(shown.map { $0 == "." ? "." : "8" })
        ZStack(alignment: .trailing) {
            MonoNumber(text: ghost, size: size, color: ClusterTheme.redGhost)
            MonoNumber(text: shown, size: size, color: isLive ? ClusterTheme.red : ClusterTheme.redDim)
                .clusterGlow(glow && isLive)
        }
        .accessibilityHidden(true)
    }
}
