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
    @EnvironmentObject private var alerts: AlertCenter
    @State private var detail: GaugeItem?
    @State private var editing = false
    @State private var controlsVisible = false
    @State private var hideControlsTask: Task<Void, Never>?
    /// Startup animation: the screen comes up dim with needles at rest, then lights up
    /// and the needles rise to their readings, every time Drive opens.
    /// How many gauges have lit up so far in the startup sequence (Int.max = all).
    @State private var litCount = 0
    @State private var introTask: Task<Void, Never>?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var prefs: Preferences { settings.prefs }

    /// Items this screen polls, in priority order (Tier 1 first).
    private func demand(landscape: Bool) -> [GaugeItem] {
        let slots = prefs.drive
        var items = [slots.bigLeft, slots.bigRight, .shortTermTrim, .longTermTrim, store.mixtureItem,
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
                        ClusterDriveLayout(landscape: landscape, size: geo.size, litCount: litCount,
                                           insets: geo.safeAreaInsets, onSelect: { detail = $0 },
                                           onEdit: { editing = true })
                    case .dipstick:
                        DipstickDriveLayout(landscape: landscape, size: geo.size, litCount: litCount,
                                            onSelect: { detail = $0 },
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
            playIntro()
        }
        .onChange(of: prefs.keepAwake) { UIApplication.shared.isIdleTimerDisabled = $0 }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            hideControlsTask?.cancel()
            introTask?.cancel()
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

    /// Startup sequence, every time Drive opens: everything starts dim, then each gauge lights
    /// up in turn (big dials first, needles rising as they light), like a dash at key-on.
    private func playIntro() {
        litCount = 0
        introTask?.cancel()
        introTask = Task {
            try? await Task.sleep(for: .milliseconds(400))   // let the rotation settle
            for step in 1...Self.introSteps {
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.7, dampingFraction: 0.62)) { litCount = step }
                try? await Task.sleep(for: .milliseconds(step <= 2 ? 260 : 160))
            }
            guard !Task.isCancelled else { return }
            litCount = .max
        }
    }

    /// Number of gauges in the light-up order (both themes use 8).
    private static let introSteps = 8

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

extension View {
    /// Dim until this gauge's turn in the startup sequence.
    fileprivate func introLit(_ lit: Bool) -> some View { opacity(lit ? 1 : 0.28) }
}

// MARK: - Dipstick theme

private struct DipstickDriveLayout: View {
    let landscape: Bool
    let size: CGSize
    /// Startup sequence: gauges with an order below this are lit.
    var litCount = Int.max
    let onSelect: (GaugeItem) -> Void
    let onEdit: () -> Void

    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var fuel: FuelTracker
    @EnvironmentObject private var alerts: AlertCenter

    private var units: UnitPreferences { settings.units }
    private func v(_ item: GaugeItem) -> ItemValue { ItemValue(item, store: store, prefs: units, alerts: alerts) }

    var body: some View {
        let slots = settings.prefs.drive
        if landscape {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 10) {
                    DriveStatus(state: store.state, isSimulated: store.isSimulated, isGuest: store.isGuestCar)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 0)
                    HStack(spacing: 12) {
                        gauge(slots.bigLeft, size: gaugeSize, order: 0)
                        gauge(slots.bigRight, size: gaugeSize, order: 1)
                    }
                    Spacer(minLength: 0)
                    footer
                }
                .frame(maxWidth: size.width * 0.48)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    fuelTrimTile.introLit(litCount > 2)
                    tile(store.mixtureItem, order: 3)
                    tile(.intakeAir, order: 4)
                    throttleTile.introLit(litCount > 5)
                    tile(.load, order: 6)
                    tile(.fuelSystem, order: 7)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        } else {
            ScrollView {
                VStack(spacing: 14) {
                    DriveStatus(state: store.state, isSimulated: store.isSimulated, isGuest: store.isGuestCar)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ConnectionDetail(state: store.state)
                    HStack(spacing: 12) {
                        gauge(slots.bigLeft, size: gaugeSize, order: 0)
                        gauge(slots.bigRight, size: gaugeSize, order: 1)
                    }
                    .frame(maxWidth: .infinity)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                        fuelTrimTile.introLit(litCount > 2)
                        tile(store.mixtureItem, order: 3)
                        tile(.intakeAir, order: 4)
                        throttleTile.introLit(litCount > 5)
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

    private func gauge(_ item: GaugeItem, size: CGFloat, order: Int) -> some View {
        Button { onSelect(item) } label: { ItemArcGauge(value: v(item), size: size, atRest: litCount <= order) }
            .buttonStyle(.plain)
            .accessibilityHint("Shows trip minimum, maximum and the last minute")
    }

    private func tile(_ item: GaugeItem, order: Int) -> some View {
        Button { onSelect(item) } label: {
            ItemTile(value: v(item), height: tileHeight, valueSize: tileValueSize)
        }
        .buttonStyle(.plain)
        .introLit(litCount > order)
    }

    private var fuelTrimTile: some View {
        let stft = v(.shortTermTrim), ltft = v(.longTermTrim)
        return Button { onSelect(.longTermTrim) } label: {
            DualReadoutTile(label: "Fuel trim",
                            top: .init(label: "STFT", valueText: stft.text),
                            bottom: .init(label: "LTFT", valueText: ltft.text),
                            unit: "%", isStale: stft.isStale || ltft.isStale, alert: ltft.alertLevel, height: tileHeight,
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
            if let gas = FuelLeft(fuel.tank, units: units, isGuest: store.isGuestCar) {
                tripStat("Range", "\(gas.rangeText) \(gas.rangeUnit)")
            }
            if let economy = DriveEconomy(fuel: fuel, units: units, isGuest: store.isGuestCar) {
                tripStat("\(economy.unit) now / trip", "\(economy.live ?? "--") / \(economy.trip ?? "--")")
            }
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

/// Drive's economy readouts; nil when fuel isn't being counted (no full fill-up yet, demo,
/// guest car).
struct DriveEconomy {
    let live: String?, trip: String?, unit: String

    @MainActor init?(fuel: FuelTracker, units: UnitPreferences, isGuest: Bool) {
        guard !isGuest, fuel.tank.isTracking, fuel.recentFuel != nil || fuel.tripFuel.km > 0 else { return nil }
        let u = FuelUnits(units)
        live = u.liveEconomyText(fuel.recentFuel)
        trip = u.tripEconomyText(fuel.tripFuel)
        unit = u.economyShortUnit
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
    /// Startup sequence: gauges with an order below this are lit.
    var litCount = Int.max
    /// Safe-area insets: in landscape the small gauges extend into the side insets (the screen
    /// corners are free; the Dynamic Island is mid-height), leaving more width for the big dials.
    var insets = EdgeInsets()
    let onSelect: (GaugeItem) -> Void
    let onEdit: () -> Void

    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var fuel: FuelTracker
    @EnvironmentObject private var alerts: AlertCenter

    private var units: UnitPreferences { settings.units }
    private var glow: Bool { settings.prefs.glow }
    private func v(_ item: GaugeItem) -> ItemValue { ItemValue(item, store: store, prefs: units, alerts: alerts) }

    var body: some View {
        let slots = settings.prefs.drive
        if landscape {
            ZStack {
                // Big dials across the full width, right under the status line.
                VStack(spacing: 0) {
                    Color.clear.frame(height: Self.statusHeight)
                    HStack(spacing: Self.landscapeGap) {
                        dial(slots.bigLeft, order: 0)
                        readoutColumn.frame(width: Self.readoutColumnWidth)
                        dial(slots.bigRight, order: 1)
                    }
                    .frame(height: dialSize)
                    Spacer(minLength: 0)
                }
                // Small gauges low in the screen corners, like the real cluster's temp and fuel
                // gauges, with the trip LCD between them. They use the side and bottom insets
                // (the Dynamic Island is mid-height and the home indicator is hidden on Drive).
                VStack {
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom) {
                        mini(slots.smallLeft, side: .left, width: miniWidth).introLit(litCount > 5)
                        Spacer(minLength: 0)
                        HStack(spacing: 24) {
                            if let gas = fuelLeft { lcd("Gas", gas.amountText, digits: 3, unit: gas.amountUnit) }
                            tripReadout
                            if let gas = fuelLeft { lcd("Range", gas.rangeText, digits: 3, unit: gas.rangeUnit) }
                            if let economy { economyLCD(economy) }
                        }
                        .introLit(litCount > 7)
                        Spacer(minLength: 0)
                        mini(slots.smallRight, side: .right, width: miniWidth).introLit(litCount > 6)
                    }
                    .padding(.horizontal, cornerMargin)
                    .padding(.bottom, bottomMargin)
                }
                .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
                // Status floats top-center, in the gap between the dial tops. Only shown when it
                // matters (or DEMO), so normally the screen is gauges only.
                VStack {
                    DriveStatus(state: store.state, isSimulated: store.isSimulated, isGuest: store.isGuestCar, cluster: true)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                    Spacer(minLength: 0)
                }
            }
        } else {
            VStack(spacing: 10) {
                DriveStatus(state: store.state, isSimulated: store.isSimulated, isGuest: store.isGuestCar, cluster: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ConnectionDetail(state: store.state)
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    dial(slots.bigLeft, order: 0)
                    dial(slots.bigRight, order: 1)
                }
                Spacer(minLength: 0)
                readoutRow
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    mini(slots.smallLeft, side: .left, width: miniWidth).introLit(litCount > 5)
                    Spacer(minLength: 4)
                    tripReadout.introLit(litCount > 7)
                    Spacer(minLength: 4)
                    mini(slots.smallRight, side: .right, width: miniWidth).introLit(litCount > 6)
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
    /// Small top margin above the dials (the status no longer takes a row).
    private static let statusHeight: CGFloat = 6

    /// Height of a small gauge: its arc (0.62 × width) plus the label/readout line.
    private var miniHeight: CGFloat { miniWidth * 0.62 + 26 }

    /// Landscape: as big as fits between the status line and the corner gauges, and across the width.
    private var dialSize: CGFloat {
        guard landscape else { return min(200, (size.width - 42) / 2) }
        let byHeight = size.height + insets.bottom - Self.statusHeight - miniHeight - bottomMargin
        let byWidth = (size.width - Self.readoutColumnWidth - 2 * Self.landscapeGap) / 2
        return max(120, min(byHeight, byWidth))
    }

    private var miniWidth: CGFloat { landscape ? 100 : min(150, (size.width - 32) * 0.38) }

    /// Distance of the corner gauges from the screen edges. Phones with insets (Face ID models)
    /// have strongly rounded display corners, so keep text clear of the curve; square-cornered
    /// phones like the iPhone 8 have no insets and use the small fixed margin.
    private var cornerMargin: CGFloat { max(10, max(insets.leading, insets.trailing) * 0.5) }
    private var bottomMargin: CGFloat { max(4, insets.bottom * 0.7) }

    private var tripReadout: some View {
        VStack(spacing: 2) {
            clusterLabel("Trip")
            ClusterReadout(text: tripDigits, digits: 5, size: 20, isLive: store.isLive, glow: glow)
            clusterLabel(units.speed == .milesPerHour ? "mi" : "km")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Trip distance \(tripDistance(store.tripDistanceKm, units))")
    }

    private var fuelLeft: FuelLeft? { FuelLeft(fuel.tank, units: units, isGuest: store.isGuestCar) }
    private var economy: DriveEconomy? { DriveEconomy(fuel: fuel, units: units, isGuest: store.isGuestCar) }

    /// Live or trip-average economy; tap switches.
    private func economyLCD(_ economy: DriveEconomy) -> some View {
        let showsTrip = settings.prefs.economyShowsTrip
        let text = showsTrip ? economy.trip : economy.live
        return VStack(spacing: 2) {
            clusterLabel(economy.unit)
            ClusterReadout(text: text, digits: 4, size: 20, isLive: store.isLive && text != nil, glow: glow)
            clusterLabel(showsTrip ? "trip" : "now")
        }
        .contentShape(Rectangle())
        .onTapGesture { settings.prefs.economyShowsTrip.toggle() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(showsTrip ? "Trip average" : "Live") economy, \(text ?? "no data") \(economy.unit)")
        .accessibilityHint("Double-tap to switch between live and trip average")
        .accessibilityAddTraits(.isButton)
    }

    private func lcd(_ label: String, _ text: String, digits: Int, unit: String) -> some View {
        VStack(spacing: 2) {
            clusterLabel(label)
            ClusterReadout(text: text, digits: digits, size: 20, isLive: store.isLive, glow: glow)
            clusterLabel(unit)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Estimated \(label == "Gas" ? "gas left" : "range"), \(text) \(unit)")
    }

    private var tripDigits: String {
        String(format: "%.1f", UnitConverter.display(store.tripDistanceKm, unit: .kilometers, prefs: units).value)
    }

    private func dial(_ item: GaugeItem, order: Int) -> some View {
        Button { onSelect(item) } label: {
            ItemClusterDial(value: v(item), size: dialSize, glow: glow, atRest: litCount <= order)
        }
        .introLit(litCount > order)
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
        let candidates: [GaugeItem] = [.shortTermTrim, .longTermTrim, store.mixtureItem,
                                       settings.prefs.throttleShowsLoad ? .load : .throttle]
        return Array(candidates.filter { !slots.contains($0) }.prefix(3))
    }

    private var readoutRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(readoutItems.enumerated()), id: \.element) { index, item in
                readout(item).frame(maxWidth: .infinity).introLit(litCount > 2 + index)
            }
        }
    }

    private var readoutColumn: some View {
        VStack(spacing: max(14, dialSize * 0.08)) {
            ForEach(Array(readoutItems.enumerated()), id: \.element) { index, item in
                readout(item).introLit(litCount > 2 + index)
            }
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
            if let economy {
                clusterLabel(economy.unit)
                Text("\(economy.live ?? "--") / \(economy.trip ?? "--")")
                    .font(.readout(14, relativeTo: .footnote))
                    .foregroundStyle(ClusterTheme.red)
                    .accessibilityLabel("Economy now \(economy.live ?? "no data"), trip \(economy.trip ?? "no data") \(economy.unit)")
            }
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
