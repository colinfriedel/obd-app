import SwiftUI
import WidgetKit

/// Lock Screen widget: miles of range left, in a ring that empties with the tank.
/// Tapping it opens the Drive screen.
struct RangeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: RangeSnapshot.widgetKind, provider: RangeProvider()) { entry in
            RangeWidgetView(snapshot: entry.snapshot)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(RangeSnapshot.driveURL)
        }
        .configurationDisplayName("Range")
        .description("Miles left in the tank, estimated by RSX Gauges.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct RangeEntry: TimelineEntry {
    var date: Date
    var snapshot: RangeSnapshot?
}

struct RangeProvider: TimelineProvider {
    func placeholder(in context: Context) -> RangeEntry {
        RangeEntry(date: Date(), snapshot: .init(rangeText: "147", unit: "mi", fraction: 0.45, isLow: false, updated: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (RangeEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : RangeEntry(date: Date(), snapshot: RangeSnapshot.read()))
    }

    /// The app asks for a redraw when the range changes; the hourly refresh is a fallback.
    func getTimeline(in context: Context, completion: @escaping (Timeline<RangeEntry>) -> Void) {
        let entry = RangeEntry(date: Date(), snapshot: RangeSnapshot.read())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(3600))))
    }
}

struct RangeWidgetView: View {
    let snapshot: RangeSnapshot?

    var body: some View {
        let text = snapshot?.rangeText
        Gauge(value: text == nil ? 0 : snapshot?.fraction ?? 0) {
            Image(systemName: "fuelpump.fill")
        } currentValueLabel: {
            VStack(spacing: -2) {
                if snapshot?.isLow == true {
                    Image(systemName: "fuelpump.fill").font(.system(size: 8))
                }
                Text(text ?? "--")
                    .font(.system(size: (text?.count ?? 2) > 3 ? 15 : 19, weight: .semibold, design: .rounded))
                    .minimumScaleFactor(0.6)
                Text(snapshot?.unit ?? "mi")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .widgetAccentable()
        .accessibilityLabel(text.map { "Range \($0) \(snapshot?.unit == "km" ? "kilometers" : "miles")" } ?? "Range not available yet")
    }
}
