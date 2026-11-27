//
//  LiveTiles.swift
//  DipstickDesign
//

import SwiftUI

/// One sample for a sparkline.
nonisolated public struct SparkPoint: Sendable, Equatable {
    public let time: Date
    public let value: Double
    public init(time: Date, value: Double) {
        self.time = time
        self.value = value
    }
}

/// Shared tile chrome for live values: label, optional STALE tag, alert border with icon.
private struct LiveTileChrome<Content: View>: View {
    let label: String
    let isStale: Bool
    let alert: GaugeZones.Level
    let footnote: String?
    let height: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if alert != .normal {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(alert == .alert ? Theme.red : Theme.amber)
                }
                SmallCapsLabel(label)
                Spacer(minLength: 4)
                if isStale {
                    SmallCapsLabel("Stale", color: Theme.faint)
                } else if let footnote {
                    Text(footnote)
                        .font(.readout(10, relativeTo: .caption2))
                        .foregroundStyle(Theme.faint)
                }
            }
            Spacer(minLength: 4)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .panel(radius: Theme.Radius.tile,
               border: alert == .alert ? Theme.red : alert == .caution ? Theme.amber : Theme.panelBorder,
               lineWidth: alert == .normal ? 1 : 2)
    }
}

/// `ReadoutTile` for live data: dims to `Theme.faint` with a STALE tag when data stops,
/// and gets a red/amber border plus a warning icon while an alert is active.
public struct LiveReadoutTile: View {
    let label: String
    let valueText: String?
    let unit: String
    var isStale: Bool
    var alert: GaugeZones.Level
    var footnote: String?
    var height: CGFloat
    var size: CGFloat
    let accessibilityText: String

    /// - Parameter footnote: small text top-right, e.g. the measured refresh rate ("2.1/s").
    public init(label: String, valueText: String?, unit: String, isStale: Bool = false,
                alert: GaugeZones.Level = .normal, footnote: String? = nil, height: CGFloat = 92,
                size: CGFloat = 30, accessibilityText: String) {
        self.label = label
        self.valueText = valueText
        self.unit = unit
        self.isStale = isStale
        self.alert = alert
        self.footnote = footnote
        self.height = height
        self.size = size
        self.accessibilityText = accessibilityText
    }

    public var body: some View {
        LiveTileChrome(label: label, isStale: isStale, alert: alert, footnote: footnote, height: height) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                MonoNumber(text: valueText ?? "--", size: size,
                           color: valueText == nil || isStale ? Theme.faint : Theme.text)
                Text(unit)
                    .font(.dipstick(11, relativeTo: .caption2))
                    .foregroundStyle(Theme.muted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText + (isStale ? ", stale" : ""))
    }
}

/// Two values in one tile, e.g. short-term trim over long-term trim.
public struct DualReadoutTile: View {
    public struct Line: Sendable {
        public let label: String
        public let valueText: String?
        public init(label: String, valueText: String?) {
            self.label = label
            self.valueText = valueText
        }
    }

    let label: String
    let top: Line
    let bottom: Line
    let unit: String
    var isStale: Bool
    var alert: GaugeZones.Level
    var height: CGFloat
    let accessibilityText: String

    public init(label: String, top: Line, bottom: Line, unit: String, isStale: Bool = false,
                alert: GaugeZones.Level = .normal, height: CGFloat = 92, accessibilityText: String) {
        self.label = label
        self.top = top
        self.bottom = bottom
        self.unit = unit
        self.isStale = isStale
        self.alert = alert
        self.height = height
        self.accessibilityText = accessibilityText
    }

    public var body: some View {
        LiveTileChrome(label: label, isStale: isStale, alert: alert, footnote: nil, height: height) {
            VStack(alignment: .leading, spacing: 2) {
                row(top)
                row(bottom)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText + (isStale ? ", stale" : ""))
    }

    private func row(_ line: Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(line.label.uppercased())
                .font(.dipstick(9, .semibold, relativeTo: .caption2))
                .tracking(1)
                .foregroundStyle(Theme.faint)
                .frame(width: 32, alignment: .leading)
            MonoNumber(text: line.valueText ?? "--", size: 21,
                       color: line.valueText == nil || isStale ? Theme.faint : Theme.text)
            Text(unit)
                .font(.dipstick(10, relativeTo: .caption2))
                .foregroundStyle(Theme.muted)
        }
    }
}

/// A 60-second line in the accent color, no axes.
public struct Sparkline: View {
    let points: [SparkPoint]
    var window: TimeInterval
    var now: Date
    var color: Color
    var lineWidth: CGFloat
    /// Fixed vertical range; nil scales to the data.
    var range: ClosedRange<Double>?

    public init(points: [SparkPoint], window: TimeInterval = 60, now: Date = Date(),
                color: Color = Theme.accent, lineWidth: CGFloat = 1.5, range: ClosedRange<Double>? = nil) {
        self.points = points
        self.window = window
        self.now = now
        self.color = color
        self.lineWidth = lineWidth
        self.range = range
    }

    public var body: some View {
        GeometryReader { proxy in
            let visible = points.filter { now.timeIntervalSince($0.time) <= window }
            let lo = range?.lowerBound ?? (visible.map(\.value).min() ?? 0)
            let hiRaw = range?.upperBound ?? (visible.map(\.value).max() ?? 1)
            let hi = hiRaw - lo < 1e-9 ? lo + 1 : hiRaw
            Path { path in
                for (i, p) in visible.enumerated() {
                    let x = proxy.size.width * (1 - now.timeIntervalSince(p.time) / window)
                    let y = proxy.size.height * (1 - (p.value - lo) / (hi - lo))
                    let point = CGPoint(x: x, y: min(max(y, 0), proxy.size.height))
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// A tile with the current value and a 60 s sparkline underneath.
public struct SparklineTile: View {
    let label: String
    let valueText: String?
    let unit: String
    let points: [SparkPoint]
    var now: Date
    var isStale: Bool
    var alert: GaugeZones.Level
    var footnote: String?
    var height: CGFloat
    let accessibilityText: String

    public init(label: String, valueText: String?, unit: String, points: [SparkPoint], now: Date = Date(),
                isStale: Bool = false, alert: GaugeZones.Level = .normal, footnote: String? = nil,
                height: CGFloat = 92, accessibilityText: String) {
        self.label = label
        self.valueText = valueText
        self.unit = unit
        self.points = points
        self.now = now
        self.isStale = isStale
        self.alert = alert
        self.footnote = footnote
        self.height = height
        self.accessibilityText = accessibilityText
    }

    public var body: some View {
        LiveTileChrome(label: label, isStale: isStale, alert: alert, footnote: footnote, height: height) {
            HStack(alignment: .bottom, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    MonoNumber(text: valueText ?? "--", size: 22,
                               color: valueText == nil || isStale ? Theme.faint : Theme.text)
                    Text(unit)
                        .font(.dipstick(10, relativeTo: .caption2))
                        .foregroundStyle(Theme.muted)
                }
                Sparkline(points: points, now: now, color: isStale ? Theme.faint : Theme.accent)
                    .frame(height: 30)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText + (isStale ? ", stale" : ""))
    }
}
