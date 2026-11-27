import DipstickDesign
import OBDKit
import SwiftUI
import UIKit

/// The glance screen: full-screen gauges in landscape, readable at arm's length, kept awake, dimmable.
/// No tab bar or status bar. Tap an empty spot to reveal Edit and Exit for a few seconds.
struct DriveView: View {
    var onExit: () -> Void = {}

    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings
    @State private var detail: GaugeItem?
    @State private var editing = false
    @State private var controlsVisible = false
    @State private var hideControlsTask: Task<Void, Never>?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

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
                // Taps on empty space (not on a gauge) reveal the controls.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { revealControls() }
                    .accessibilityHidden(true)
                Group {
                    switch prefs.driveTheme {
                    case .cluster:
                        ClusterDriveLayout(landscape: landscape, size: geo.size, insets: geo.safeAreaInsets,
                                           onSelect: { detail = $0 },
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
                // Edit / Exit, on top of everything (including the dimming layer).
                controls
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            .onAppear { store.setDemand(demand(landscape: landscape), for: "drive") }
            .onChange(of: landscape) { store.setDemand(demand(landscape: $0), for: "drive") }
            .onChange(of: prefs) { _ in store.setDemand(demand(landscape: landscape), for: "drive") }
        }
        .background((prefs.driveTheme == .cluster ? ClusterTheme.ground : Theme.ground).ignoresSafeArea())
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = prefs.keepAwake
            // Drive is always landscape, even with the phone's orientation lock on.
            Orientation.landscape()
        }
        .onChange(of: prefs.keepAwake) { UIApplication.shared.isIdleTimerDisabled = $0 }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            hideControlsTask?.cancel()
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

    // MARK: Controls

    private var isCluster: Bool { prefs.driveTheme == .cluster }

    @ViewBuilder
    private var controls: some View {
        // Always shown with VoiceOver, which can't reveal them by tapping empty space.
        if controlsVisible || voiceOver {
            HStack(spacing: 10) {
                controlButton("slider.horizontal.3", label: "Edit Drive layout") { editing = true }
                controlButton("xmark", label: "Leave Drive") { onExit() }
            }
            // Below the status strip: with the status bar hidden, iOS keeps the top edge for the
            // notification-center pull-down, and taps there don't reach the app.
            .padding(.top, 44)
            .padding(.trailing, 12)
            .transition(.opacity)
        }
    }

    private func controlButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            revealControls()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isCluster ? ClusterTheme.red : Theme.text)
                .frame(width: 44, height: 44)
                .background(Circle().fill(isCluster ? Color.black.opacity(0.7) : Theme.controlFill))
                .overlay(Circle().strokeBorder(isCluster ? ClusterTheme.redDim : Theme.controlBorder, lineWidth: 1))
        }
        .accessibilityLabel(label)
    }

    private func revealControls() {
        withAnimation(.easeOut(duration: 0.15)) { controlsVisible = true }
        hideControlsTask?.cancel()
        hideControlsTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.3)) { controlsVisible = false }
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
                    Spacer(minLength: 0)
                    HStack(spacing: 12) {
                        gauge(slots.bigLeft, size: gaugeSize)
                        gauge(slots.bigRight, size: gaugeSize)
                    }
                    Spacer(minLength: 0)
                    footer
                }
                .frame(maxWidth: size.width * 0.48)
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
        landscape ? min(size.height - 100, (size.width * 0.48 - 12) / 2) : min(170, (size.width - 44) / 2)
    }

    /// Landscape tiles share the full height in three rows.
    private var tileHeight: CGFloat { landscape ? max(92, (size.height - 16 - 20) / 3) : 92 }
    private var tileValueSize: CGFloat { landscape ? 38 : 30 }

    private func gauge(_ item: GaugeItem, size: CGFloat) -> some View {
        Button { onSelect(item) } label: { ItemArcGauge(value: v(item), size: size) }
            .buttonStyle(.plain)
            .accessibilityHint("Shows trip minimum, maximum and the last minute")
    }

    private func tile(_ item: GaugeItem) -> some View {
        Button { onSelect(item) } label: {
            ItemTile(value: v(item), height: tileHeight, valueSize: tileValueSize)
        }
        .buttonStyle(.plain)
    }

    private var fuelTrimTile: some View {
        let stft = v(.shortTermTrim), ltft = v(.longTermTrim)
        return Button { onSelect(.longTermTrim) } label: {
            DualReadoutTile(label: "Fuel trim",
                            top: .init(label: "STFT", valueText: stft.text),
                            bottom: .init(label: "LTFT", valueText: ltft.text),
                            unit: "%", isStale: stft.isStale || ltft.isStale, height: tileHeight,
                            accessibilityText: "Fuel trim, short term \(stft.text ?? "no data"), long term \(ltft.text ?? "no data") percent")
        }
        .buttonStyle(.plain)
    }

    /// Tap toggles between throttle position and engine load.
    private var throttleTile: some View {
        let item: GaugeItem = settings.prefs.throttleShowsLoad ? .load : .throttle
        return ItemTile(value: v(item), height: tileHeight, valueSize: tileValueSize)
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
    /// Safe-area insets: in landscape the small gauges extend into the side insets (the screen
    /// corners are free; the Dynamic Island is mid-height), leaving more width for the big dials.
    var insets = EdgeInsets()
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
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    ConnectionStatusView(state: store.state, isSimulated: store.isSimulated, cluster: true)
                        .padding(.horizontal, 12)
                    HStack(spacing: Self.landscapeGap) {
                        dial(slots.bigLeft)
                        readoutColumn.frame(width: Self.readoutColumnWidth)
                        dial(slots.bigRight)
                    }
                    .frame(maxHeight: .infinity)
                }
                // Small gauges low in the screen corners, outside the dials, like the real cluster.
                HStack(alignment: .bottom) {
                    mini(slots.smallLeft, side: .left, width: miniWidth)
                    Spacer(minLength: 0)
                    mini(slots.smallRight, side: .right, width: miniWidth)
                }
                .padding(.horizontal, Self.cornerMargin)
                .ignoresSafeArea(.container, edges: .horizontal)
            }
            .padding(.vertical, 4)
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

    private static let readoutColumnWidth: CGFloat = 88
    private static let landscapeGap: CGFloat = 12
    private static let cornerMargin: CGFloat = 10

    private var dialSize: CGFloat {
        guard landscape else { return min(200, (size.width - 42) / 2) }
        let fullWidth = size.width + insets.leading + insets.trailing
        // Dials must clear the corner gauges and stay inside the safe area, and fit under the status line.
        let clearOfMinis = (fullWidth - 2 * (miniWidth + Self.cornerMargin) - Self.readoutColumnWidth
                            - 2 * Self.landscapeGap - 12) / 2
        let insideSafeArea = (size.width - Self.readoutColumnWidth - 2 * Self.landscapeGap) / 2
        let byHeight = size.height - 40
        return max(120, min(clearOfMinis, insideSafeArea, byHeight))
    }

    private var miniWidth: CGFloat { landscape ? 104 : min(150, (size.width - 32) * 0.38) }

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
                ClusterReadout(text: value.text, digits: 4, size: 28, isLive: live, glow: glow)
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
