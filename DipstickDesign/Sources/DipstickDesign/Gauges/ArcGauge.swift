//
//  ArcGauge.swift
//  DipstickDesign
//

import SwiftUI

/// `MPGGauge` generalized: a 270° tick-mark arc for any value, with optional
/// amber/red zone ticks. Zone ticks differ from normal ticks in brightness and
/// length, not just hue. Without a value it shows the empty track and "--".
public struct ArcGauge: View {
    let value: Double?
    let range: ClosedRange<Double>
    let valueText: String
    let label: String
    let unit: String
    var zones: GaugeZones
    var size: CGFloat
    var isStale: Bool
    let accessibilityText: String

    private let sweep = 0.75            // 270°, same geometry as MPGGauge
    private let startRotation = 135.0
    private let tickCount = 28

    /// - Parameters:
    ///   - valueText: the number already formatted for display ("195", "14.1").
    ///   - accessibilityText: what VoiceOver reads, e.g. "Coolant temperature, 195 degrees".
    public init(value: Double?, range: ClosedRange<Double>, valueText: String, label: String, unit: String,
                zones: GaugeZones = .none, size: CGFloat = 160, isStale: Bool = false, accessibilityText: String) {
        self.value = value
        self.range = range
        self.valueText = valueText
        self.label = label
        self.unit = unit
        self.zones = zones
        self.size = size
        self.isStale = isStale
        self.accessibilityText = accessibilityText
    }

    private var fraction: Double {
        guard let value, range.upperBound > range.lowerBound else { return 0 }
        return min(max((value - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)
    }

    private var level: GaugeZones.Level { value.map(zones.level(for:)) ?? .normal }

    public var body: some View {
        let lineWidth = size * 0.045
        let ringInset = size * 0.1
        let showsValue = value != nil

        ZStack {
            ticks
            Circle()
                .trim(from: 0, to: sweep)
                .stroke(Theme.gaugeTick, style: StrokeStyle(lineWidth: lineWidth * 0.5, lineCap: .round))
                .rotationEffect(.degrees(startRotation))
                .padding(ringInset)
            if showsValue {
                Circle()
                    .trim(from: 0, to: sweep * fraction)
                    .stroke(isStale ? Theme.faint : Theme.accent,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(startRotation))
                    .padding(ringInset)
                    .animation(.easeOut(duration: 0.25), value: fraction)
            }
            VStack(spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    MonoNumber(text: showsValue ? valueText : "--", size: size * 0.24,
                               color: !showsValue || isStale ? Theme.gaugeEmpty : Theme.text)
                    Text(unit)
                        .font(.dipstick(size * 0.08, relativeTo: .caption2))
                        .foregroundStyle(Theme.muted)
                }
                Text(label.uppercased())
                    .font(.dipstick(size * 0.07, .semibold, relativeTo: .caption2))
                    .tracking(1.5)
                    .foregroundStyle(Theme.muted)
                if isStale && showsValue {
                    Text("STALE")
                        .font(.dipstick(size * 0.06, .semibold, relativeTo: .caption2))
                        .tracking(1.5)
                        .foregroundStyle(Theme.faint)
                } else if level != .normal {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: size * 0.07, weight: .semibold))
                        .foregroundStyle(level == .alert ? Theme.red : Theme.amber)
                }
            }
            .offset(y: size * 0.03)
        }
        .frame(width: size, height: size)
        .dynamicTypeSize(.large)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText + (isStale ? ", stale" : ""))
    }

    private func tickValue(_ index: Int) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * Double(index) / Double(tickCount)
    }

    private func tick(_ index: Int) -> some View {
        // Same clipped bands as the Cluster dial, so a wide low red zone stays a short redline.
        let v = tickValue(index)
        let tickLevel = zones.bands(in: range, redSpan: 0.15)
            .filter { $0.0.contains(v) }.map(\.1).max() ?? .normal
        let base: CGFloat = size * 0.055
        let length = tickLevel == .normal ? base : base * 1.5
        let thickness = max(1, size * (tickLevel == .normal ? 0.014 : 0.022))
        let color: Color = switch tickLevel {
        case .normal: Theme.gaugeTick
        case .caution: Theme.amber
        case .alert: Theme.red
        }
        let radius = size / 2 - size * 0.03 - (length - base) / 2
        return Capsule()
            .fill(color)
            .frame(width: length, height: thickness)
            .offset(x: radius)
            .rotationEffect(.degrees(startRotation + 270 * Double(index) / Double(tickCount)))
    }

    private var ticks: some View {
        ZStack {
            ForEach(0...tickCount, id: \.self) { tick($0) }
        }
    }
}
