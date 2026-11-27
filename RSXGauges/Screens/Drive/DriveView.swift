import DipstickDesign
import OBDKit
import SwiftUI
import UIKit

/// The glance screen: readable at arm's length, kept awake, dimmable, portrait and landscape.
struct DriveView: View {
    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings
    @State private var detail: GaugeItem?
    @State private var editing = false

    private var prefs: Preferences { settings.prefs }

    /// Items this screen polls, in priority order (Tier 1 first).
    private func demand(landscape: Bool) -> [GaugeItem] {
        let slots = prefs.drive
        var items = [slots.bigLeft, slots.bigRight, .shortTermTrim, .longTermTrim, .o2Upstream,
                     prefs.throttleShowsLoad ? .load : .throttle]
        switch prefs.driveTheme {
        case .cluster: items += [slots.smallLeft, slots.smallRight]
        case .dipstick: items += [.intakeAir] + (landscape ? [.load, .fuelSystem] : [])
        }
        // Speed isn't shown (the car's speedo has it) but trip distance is integrated from it.
        items.append(.speed)
        return items
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                Group {
                    switch prefs.driveTheme {
                    case .cluster:
                        ClusterDriveLayout(landscape: landscape, size: geo.size, onSelect: { detail = $0 },
                                           onEdit: { editing = true })
                    case .dipstick:
                        DipstickDriveLayout(landscape: landscape, size: geo.size, onSelect: { detail = $0 },
                                            onEdit: { editing = true })
                    }
                }
                // Dimming: the iPhone 8 needs a very dim mode at night.
                Color.black
                    .opacity((1 - settings.effectiveBrightness(at: store.now)) * 0.85)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            .onAppear { store.setDemand(demand(landscape: landscape), for: "drive") }
            .onChange(of: landscape) { store.setDemand(demand(landscape: $0), for: "drive") }
            .onChange(of: prefs) { _ in store.setDemand(demand(landscape: landscape), for: "drive") }
        }
        .background((prefs.driveTheme == .cluster ? ClusterTheme.ground : Theme.ground).ignoresSafeArea())
        .toolbarBackground(prefs.driveTheme == .cluster ? ClusterTheme.ground : Theme.ground, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = prefs.keepAwake
            // Drive is always landscape, even with the phone's orientation lock on.
            Orientation.landscape()
        }
        .onChange(of: prefs.keepAwake) { UIApplication.shared.isIdleTimerDisabled = $0 }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            Orientation.release()
            store.clearDemand(for: "drive")
        }
        .sheet(item: $detail) { item in
            ItemDetailSheet(item: item)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $editing) {
            DriveEditSheet()
        }
    }
}

// MARK: - Dipstick theme

private struct DipstickDriveLayout: View {
    let landscape: Bool
    let size: CGSize
    let onSelect: (GaugeItem) -> Void
    let onEdit: () -> Void

    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings

    private var units: UnitPreferences { settings.units }
    private func v(_ item: GaugeItem) -> ItemValue { ItemValue(item, store: store, prefs: units) }

    var body: some View {
        let slots = settings.prefs.drive
        if landscape {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 10) {
                    ConnectionStatusView(state: store.state, isSimulated: store.isSimulated)
                    HStack(spacing: 12) {
                        gauge(slots.bigLeft, size: gaugeSize)
                        gauge(slots.bigRight, size: gaugeSize)
                    }
                    footer
                }
                .frame(maxWidth: size.width * 0.45)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    fuelTrimTile
                    tile(.o2Upstream)
                    tile(.intakeAir)
                    throttleTile
                    tile(.load)
                    tile(.fuelSystem)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        } else {
            ScrollView {
                VStack(spacing: 14) {
                    ConnectionStatusView(state: store.state, isSimulated: store.isSimulated)
                    ConnectionDetail(state: store.state)
                    HStack(spacing: 12) {
                        gauge(slots.bigLeft, size: gaugeSize)
                        gauge(slots.bigRight, size: gaugeSize)
                    }
                    .frame(maxWidth: .infinity)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                        fuelTrimTile
                        tile(.o2Upstream)
                        tile(.intakeAir)
                        throttleTile
                    }
                    footer
                }
                .padding(16)
            }
        }
    }

    private var gaugeSize: CGFloat {
        landscape ? min(150, (size.height - 110)) : min(170, (size.width - 44) / 2)
    }

    private func gauge(_ item: GaugeItem, size: CGFloat) -> some View {
        Button { onSelect(item) } label: { ItemArcGauge(value: v(item), size: size) }
            .buttonStyle(.plain)
            .accessibilityHint("Shows trip minimum, maximum and the last minute")
    }

    private func tile(_ item: GaugeItem) -> some View {
        Button { onSelect(item) } label: { ItemTile(value: v(item)) }
            .buttonStyle(.plain)
    }

    private var fuelTrimTile: some View {
        let stft = v(.shortTermTrim), ltft = v(.longTermTrim)
        return Button { onSelect(.longTermTrim) } label: {
            DualReadoutTile(label: "Fuel trim",
                            top: .init(label: "STFT", valueText: stft.text),
                            bottom: .init(label: "LTFT", valueText: ltft.text),
                            unit: "%", isStale: stft.isStale || ltft.isStale,
                            accessibilityText: "Fuel trim, short term \(stft.text ?? "no data"), long term \(ltft.text ?? "no data") percent")
        }
        .buttonStyle(.plain)
    }

    /// Tap toggles between throttle position and engine load.
    private var throttleTile: some View {
        let item: GaugeItem = settings.prefs.throttleShowsLoad ? .load : .throttle
        return ItemTile(value: v(item))
            .contentShape(Rectangle())
            .onTapGesture { settings.prefs.throttleShowsLoad.toggle() }
            .onLongPressGesture { onSelect(item) }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Double-tap to switch between throttle and engine load")
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if let max = store.trip[.coolant]?.max {
                tripStat("Trip max coolant", GaugeItem.coolant.text(native: max, units) + " " + GaugeItem.coolant.unitSymbol(units))
            }
            tripStat("Trip", tripDistance(store.tripDistanceKm, units))
            Spacer()
            Button(action: onEdit) { Image(systemName: "slider.horizontal.3") }
                .buttonStyle(SmallControlButtonStyle())
                .accessibilityLabel("Edit Drive layout")
        }
    }

    private func tripStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            SmallCapsLabel(label)
            Text(value).font(.readout(15, relativeTo: .footnote)).foregroundStyle(Theme.text)
        }
        .accessibilityElement(children: .combine)
    }
}

func tripDistance(_ km: Double, _ units: UnitPreferences) -> String {
    let d = UnitConverter.display(km, unit: .kilometers, prefs: units)
    return String(format: "%.1f %@", d.value, d.symbol)
}

// MARK: - Cluster theme

private struct ClusterDriveLayout: View {
    let landscape: Bool
    let size: CGSize
    let onSelect: (GaugeItem) -> Void
    let onEdit: () -> Void

    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings

    private var units: UnitPreferences { settings.units }
    private var glow: Bool { settings.prefs.glow }
    private func v(_ item: GaugeItem) -> ItemValue { ItemValue(item, store: store, prefs: units) }

    var body: some View {
        let slots = settings.prefs.drive
        if landscape {
            VStack(spacing: 4) {
                ConnectionStatusView(state: store.state, isSimulated: store.isSimulated, cluster: true)
                HStack(alignment: .bottom, spacing: 8) {
                    mini(slots.smallLeft, side: .left, width: miniWidth)
                    dial(slots.bigLeft)
                    readoutColumn.frame(width: 96)
                    dial(slots.bigRight)
                    mini(slots.smallRight, side: .right, width: miniWidth)
                }
                .frame(maxHeight: .infinity)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        } else {
            VStack(spacing: 10) {
                ConnectionStatusView(state: store.state, isSimulated: store.isSimulated, cluster: true)
                ConnectionDetail(state: store.state)
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    dial(slots.bigLeft)
                    dial(slots.bigRight)
                }
                Spacer(minLength: 0)
                readoutRow
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    mini(slots.smallLeft, side: .left, width: miniWidth)
                    Spacer(minLength: 4)
                    VStack(spacing: 2) {
                        clusterLabel("Trip")
                        ClusterReadout(text: tripDigits, digits: 5, size: 20, isLive: store.isLive, glow: glow)
                        clusterLabel(units.speed == .milesPerHour ? "mi" : "km")
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Trip distance \(tripDistance(store.tripDistanceKm, units))")
                    Spacer(minLength: 4)
                    mini(slots.smallRight, side: .right, width: miniWidth)
                }
                Spacer(minLength: 0)
                footer
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var dialSize: CGFloat {
        landscape ? min(size.height - 70, (size.width - 2 * miniWidth - 96 - 60) / 2)
                  : min(200, (size.width - 42) / 2)
    }

    private var miniWidth: CGFloat { landscape ? min(130, size.width * 0.15) : min(150, (size.width - 32) * 0.38) }

    private var tripDigits: String {
        String(format: "%.1f", UnitConverter.display(store.tripDistanceKm, unit: .kilometers, prefs: units).value)
    }

    private func dial(_ item: GaugeItem) -> some View {
        Button { onSelect(item) } label: { ItemClusterDial(value: v(item), size: dialSize, glow: glow) }
            .buttonStyle(.plain)
            .accessibilityHint("Shows trip minimum, maximum and the last minute")
    }

    private func mini(_ item: GaugeItem, side: ClusterMiniGauge.Side, width: CGFloat) -> some View {
        Button { onSelect(item) } label: { ItemClusterMini(value: v(item), side: side, width: width, glow: glow) }
            .buttonStyle(.plain)
    }

    /// The indicator row between the dials: the Tier 1 items without a gauge of their own.
    private var readoutItems: [GaugeItem] {
        let slots = settings.prefs.drive.all
        let candidates: [GaugeItem] = [.shortTermTrim, .longTermTrim, .o2Upstream,
                                       settings.prefs.throttleShowsLoad ? .load : .throttle]
        return Array(candidates.filter { !slots.contains($0) }.prefix(3))
    }

    private var readoutRow: some View {
        HStack(spacing: 0) {
            ForEach(readoutItems, id: \.self) { item in
                readout(item).frame(maxWidth: .infinity)
            }
        }
    }

    private var readoutColumn: some View {
        VStack(spacing: 14) {
            ForEach(readoutItems, id: \.self) { readout($0) }
        }
    }

    private func readout(_ item: GaugeItem) -> some View {
        let value = v(item)
        let live = value.text != nil && !value.isStale
        return VStack(spacing: 2) {
            clusterLabel(item.label)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                ClusterReadout(text: value.text, digits: 4, size: landscape ? 24 : 28, isLive: live, glow: glow)
                Text(value.unit)
                    .font(.dipstick(10, relativeTo: .caption2))
                    .foregroundStyle(ClusterTheme.red.opacity(live ? 0.8 : 0.4))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if item == .throttle || item == .load { settings.prefs.throttleShowsLoad.toggle() } else { onSelect(item) }
        }
        .onLongPressGesture { onSelect(item) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.accessibilityText + (value.isStale ? ", stale" : ""))
        .accessibilityAddTraits(.isButton)
    }

    private func clusterLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.dipstick(9, .semibold, relativeTo: .caption2))
            .tracking(1.3)
            .foregroundStyle(ClusterTheme.red.opacity(0.7))
    }

    private var footer: some View {
        HStack {
            if let max = store.trip[.coolant]?.max {
                clusterLabel("Trip max coolant")
                Text(GaugeItem.coolant.text(native: max, units) + " " + GaugeItem.coolant.unitSymbol(units))
                    .font(.readout(14, relativeTo: .footnote))
                    .foregroundStyle(ClusterTheme.red)
            }
            Spacer()
            Button(action: onEdit) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ClusterTheme.red)
                    .frame(width: 44, height: 44)
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(ClusterTheme.redDim, lineWidth: 1))
            }
            .accessibilityLabel("Edit Drive layout")
        }
    }
}
