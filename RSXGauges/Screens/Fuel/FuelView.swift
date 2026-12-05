import DipstickDesign
import OBDKit
import SwiftUI

/// Volume, distance and economy in the user's units: gallons and miles with mph, liters and
/// kilometers with km/h.
struct FuelUnits {
    let isUS: Bool
    init(_ prefs: UnitPreferences) { isUS = prefs.speed == .milesPerHour }

    private var litersPer: Double { isUS ? 3.785411784 : 1 }
    private var kmPer: Double { isUS ? 1.609344 : 1 }
    var volume: String { isUS ? "gal" : "L" }
    var distance: String { isUS ? "mi" : "km" }
    var economyUnit: String { isUS ? "mpg" : "L/100 km" }

    func volume(_ liters: Double) -> Double { liters / litersPer }
    func liters(_ v: Double) -> Double { v * litersPer }
    func distance(_ km: Double) -> Double { km / kmPer }
    func km(_ d: Double) -> Double { d * kmPer }
    func economy(_ litersPerKm: Double) -> Double {
        isUS ? litersPer / litersPerKm / kmPer : litersPerKm * 100
    }

    func volumeText(_ liters: Double) -> String { String(format: "%.1f %@", volume(liters), volume) }
    func distanceText(_ km: Double) -> String { "\(Int(distance(km).rounded()).formatted()) \(distance)" }
    func economyText(_ litersPerKm: Double) -> String { String(format: "%.1f %@", economy(litersPerKm), economyUnit) }

    /// Live economy: 0 mpg stopped, 99 coasting with the injectors off (capped there);
    /// in L/100 km, nil stopped. Whole mpg (it jumps around too much for tenths).
    func liveEconomyText(_ fuel: FuelAccumulator.Increment?) -> String? {
        guard let fuel else { return nil }
        let stopped = fuel.km < 0.02   // under about 3 mph across the 15 s
        if isUS {
            if stopped { return "0" }
            return String(format: "%.0f", fuel.liters <= 0 ? 99 : min(99, economy(fuel.liters / fuel.km)))
        }
        if stopped { return nil }
        return String(format: "%.1f", min(99.9, economy(fuel.liters / fuel.km)))
    }

    /// Average over the trip, once it's long enough to mean something (1 km).
    func tripEconomyText(_ fuel: FuelAccumulator.Increment) -> String? {
        guard fuel.km >= 1, fuel.liters > 0 else { return nil }
        return String(format: "%.1f", min(99.9, economy(fuel.liters / fuel.km)))
    }

    /// "mpg" or "L/100"
    var economyShortUnit: String { isUS ? "mpg" : "L/100" }
}

/// What's left, ready to show; nil before the first full fill-up or on a guest car.
struct FuelLeft {
    let amountText: String, amountUnit: String, rangeText: String, rangeUnit: String

    init?(_ tank: FuelTank, units: UnitPreferences, isGuest: Bool) {
        guard !isGuest, let liters = tank.remainingLiters, let km = tank.rangeKm else { return nil }
        let u = FuelUnits(units)
        amountText = String(format: "%.1f", u.volume(liters))
        amountUnit = u.volume
        rangeText = "\(Int(u.distance(km)))"
        rangeUnit = u.distance
    }
}

/// More › Fuel: estimated gas and miles left, and the fill-ups that keep the estimate honest.
struct FuelView: View {
    @EnvironmentObject private var fuel: FuelTracker
    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings
    @State private var sheet: FuelSheet?
    @State private var confirmingUndo = false
    @Environment(\.openURL) private var openURL

    private var u: FuelUnits { FuelUnits(settings.units) }
    private var tank: FuelTank { fuel.tank }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if tank.isTracking { estimate } else { gettingStarted }
                Button(fuel.dipstickCar == nil ? "Log fill-up" : "Log fill-up in Dipstick") {
                    if let link = fuel.dipstickCar?.fillUpURL { openURL(link) } else { sheet = .fillUp }
                }
                .buttonStyle(PrimaryButtonStyle())
                dipstick
                if tank.isTracking { details }
                odometerSection
                if !tank.fillUps.isEmpty { history }
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Tank")
                    Button { sheet = .capacity } label: {
                        FormRow("Tank size", subtitle: "Check the owner's manual") { valueText(u.volumeText(tank.capacityLiters)) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .panel()
                }
                Text("An estimate: this car doesn't report its fuel level or airflow, so the app works it out from manifold pressure, RPM, intake temperature and the air-fuel sensor. Demo data and guest cars never count. Don't rely on it to avoid running out; the gauge in the dash is the real one.")
                    .font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .dipstickScreen()
        .navigationTitle("Fuel")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sheet) { if $0 == .car { DipstickCarSheet() } else { FuelEntrySheet(kind: $0) } }
        .alert("Remove the last fill-up?", isPresented: $confirmingUndo) {
            Button("Remove", role: .destructive) { fuel.undoLastFill() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The estimate goes back to what it was before it, minus what you've burned since.")
        }
    }

    @ViewBuilder
    private var dipstick: some View {
        if !fuel.dipstickCars.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Dipstick")
                // A sheet, not a Menu: this screen refreshes constantly, which makes a menu ignore taps.
                Button { sheet = .car } label: {
                    FormRow("Car", subtitle: fuel.dipstickCar == nil ? "Choose which one is this car" : "Fill-ups, trips and odometer come from Dipstick") {
                        valueText(fuel.dipstickCar?.name ?? "Choose")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .panel()
            }
        }
    }

    private var gettingStarted: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Start with a full tank").font(.dipstick(16, .semibold, relativeTo: .body)).foregroundStyle(Theme.text)
            Text(fuel.dipstickCar == nil
                 ? "Next time you fill up all the way, log it here with the odometer. From then on the app counts what you burn. Each full fill-up after that corrects the estimate."
                 : "Dipstick has no full fill-up for this car yet. Log one there and the app counts from it.")
                .font(.dipstick(13, relativeTo: .body)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }

    @ViewBuilder
    private var estimate: some View {
        let liters = tank.remainingLiters ?? 0, km = tank.rangeKm ?? 0
        TileRow {
            ReadoutTile("Gas left") { big(String(format: "%.1f", u.volume(liters)), u.volume) }
            ReadoutTile("Range") { big("\(Int(u.distance(km)))", u.distance) }
        }
        VStack(alignment: .leading, spacing: 4) {
            Text("About ±\(u.volumeText(tank.plusMinusLiters)). Range stops \(u.volumeText(tank.reserveLiters)) short of empty.")
            Text(tank.checkedTanks == 0
                 ? "Not calibrated yet: the next full fill-up the app has followed will do it."
                 : "Calibrated on \(tank.checkedTanks) tank\(tank.checkedTanks == 1 ? "" : "s").")
            if tank.startedBeforeCounting {
                Text("This tank was filled before the app started counting, so it's going by trips and the odometer for the earlier miles. Update the odometer for a better number.")
            }
        }
        .font(.dipstick(12, relativeTo: .caption))
        .foregroundStyle(Theme.muted)
        .fixedSize(horizontal: false, vertical: true)
        ProgressView(value: min(max(liters / tank.capacityLiters, 0), 1)).tint(Theme.accent)
            .accessibilityHidden(true)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("This tank")
            VStack(spacing: 0) {
                FormRow("Used") { valueText(u.volumeText(tank.usedLiters)) }
                FormDivider()
                FormRow("Driven") { valueText(u.distanceText(tank.kmSinceFull)) }
                FormDivider()
                FormRow("Economy used for range", subtitle: tank.isEconomyAssumed ? "Assumed until you've driven a bit" : nil) {
                    valueText(u.economyText(tank.litersPerKm))
                }
                FormDivider()
                FormRow("Burning now") {
                    valueText(fuel.litersPerHour.map { String(format: "%.1f %@/h", u.volume($0), u.volume) } ?? "--")
                }
                FormDivider()
                FormRow("Economy now", subtitle: "Last 15 seconds") {
                    valueText(u.liveEconomyText(fuel.recentFuel).map { "\($0) \(u.economyUnit)" } ?? "--")
                }
                FormDivider()
                FormRow("Economy this trip", subtitle: "Same trip as Drive") {
                    valueText(u.tripEconomyText(fuel.tripFuel).map { "\($0) \(u.economyUnit)" } ?? "--")
                }
                FormDivider()
                if tank.missedKm > 0 {
                    FormRow("Not seen by the app", subtitle: "From trips and the odometer, counted at your average") {
                        valueText(u.distanceText(tank.missedKm))
                    }
                    FormDivider()
                }
            }
            .panel()
        }
    }

    /// The estimated odometer; tap to enter the real one.
    private var odometerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Odometer")
            Button { sheet = .odometer } label: {
                FormRow("Odometer", subtitle: odometerSubtitle) {
                    valueText(tank.estimatedOdometerKm.map { "≈ " + u.distanceText($0) } ?? "Enter")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .panel()
        }
    }

    private var odometerSubtitle: String {
        guard let reading = tank.odometerReading else {
            return "Enter it once. Fill-ups with an odometer keep it current after that."
        }
        var text = "\(u.distanceText(reading.km)) on \(reading.date.formRowText), plus \(u.distanceText(tank.kmSinceOdometerReading)) driven since"
        if tank.checkedOdometerLegs > 0 {
            let fills = tank.checkedOdometerLegs + 1
            text += String(format: ". Mile count corrected %+.1f%% from %d fill-ups", (tank.distanceCalibration - 1) * 100, fills)
        }
        return text + ". Tap to correct it."
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Fill-ups") {
                if fuel.dipstickCar == nil {
                    Button("Remove last") { confirmingUndo = true }.buttonStyle(SmallControlButtonStyle())
                }
            }
            PanelList(Array(tank.fillUps.reversed().prefix(5))) { f in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.date.formRowText).font(.dipstick(14, relativeTo: .body)).foregroundStyle(Theme.text)
                        Text(subtitle(f)).font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    valueText(u.volumeText(f.liters))
                }
            }
        }
    }

    private func subtitle(_ f: FuelTank.FillUp) -> String {
        var parts = [f.isFull ? "Full" : "Partial"]
        if let odo = f.odometerKm { parts.append(u.distanceText(odo)) }
        let check = tank.check(for: f)
        if let check { parts.append(u.economyText(check.litersPerKm)) }
        if let e = check?.estimateError { parts.append(String(format: "estimate %+.0f%%", e * 100)) }
        return parts.joined(separator: " · ")
    }

    private func big(_ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            MonoNumber(text: value, size: 34)
            Text(unit).font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.muted)
        }
    }

    private func valueText(_ s: String) -> some View {
        Text(s).font(.readout(15, relativeTo: .body)).foregroundStyle(Theme.text)
    }
}

private enum FuelSheet: String, Identifiable {
    case fillUp, odometer, capacity, car
    var id: String { rawValue }
}

private struct DipstickCarSheet: View {
    @EnvironmentObject private var fuel: FuelTracker
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                PanelList(fuel.dipstickCars) { car in
                    Button {
                        fuel.chooseDipstickCar(car)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(car.name).font(.dipstick(16, .semibold, relativeTo: .body)).foregroundStyle(Theme.text)
                                Text(car.yearMakeModel).font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            if car.id == fuel.dipstickCar?.id {
                                Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
            .dipstickScreen()
            .navigationTitle("Which car is this?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct FuelEntrySheet: View {
    @EnvironmentObject private var fuel: FuelTracker
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    let kind: FuelSheet

    @State private var amount = ""
    @State private var odometer = ""
    @State private var isFull = true
    @State private var error: String?

    private var u: FuelUnits { FuelUnits(settings.units) }
    private var title: String {
        switch kind {
        case .fillUp: "Log fill-up"
        case .odometer: "Update odometer"
        case .capacity, .car: "Tank size"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(spacing: 0) {
                        if kind != .odometer { field(kind == .capacity ? "Holds" : "Pumped", $amount, u.volume, .decimalPad) }
                        if kind == .fillUp {
                            FormDivider()
                            Toggle(isOn: $isFull) { SmallCapsLabel("Filled all the way") }
                                .tint(Theme.accent)
                                .frame(minHeight: 44).padding(.horizontal, 16).padding(.vertical, 6)
                            FormDivider()
                        }
                        if kind != .capacity { field("Odometer", $odometer, u.distance, .decimalPad) }
                    }
                    .panel()
                    Text(note).font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                    if let error { StatusLine(status: .alert, text: error) }
                }
                .padding(16)
            }
            .dipstickScreen()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .onAppear {
                if kind == .capacity { amount = String(format: "%.1f", u.volume(fuel.tank.capacityLiters)) }
                if kind == .odometer, let km = fuel.tank.estimatedOdometerKm { odometer = "\(Int(u.distance(km).rounded()))" }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var note: String {
        switch kind {
        case .fillUp: "Log it at the pump, before driving off. The odometer is optional, but the estimate only corrects itself between two full fill-ups that both have one."
        case .odometer: "What the odometer in the dash says now. The estimate counts on from it, and any miles since the last full fill-up that the app didn't see are counted at your average economy."
        case .capacity, .car: "Used as the level after a full fill-up."
        }
    }

    private func field(_ label: String, _ text: Binding<String>, _ unit: String, _ keyboard: UIKeyboardType) -> some View {
        FormRow(label) {
            HStack(spacing: 6) {
                TextField("0", text: text)
                    .keyboardType(keyboard)
                    .multilineTextAlignment(.trailing)
                    .font(.readout(17, relativeTo: .body))
                    .foregroundStyle(Theme.text)
                    .frame(width: 130)
                    .accessibilityLabel(label)
                Text(unit).font(.dipstick(13, relativeTo: .body)).foregroundStyle(Theme.muted)
            }
        }
    }

    /// Plain digits with one decimal separator ("," accepted where that's the decimal key).
    private func number(_ text: String) -> Double? {
        guard let v = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              v.isFinite, v > 0 else { return nil }
        return v
    }

    private func save() {
        error = nil
        let odo = number(odometer)
        if !odometer.isEmpty, odo == nil { error = "The odometer isn't a number."; return }
        switch kind {
        case .fillUp:
            guard let v = number(amount) else { error = "Enter how much you pumped."; return }
            do {
                try fuel.fill(liters: u.liters(v), isFull: isFull, odometerKm: odo.map(u.km))
                dismiss()
            } catch FuelTank.FillUpError.badAmount {
                error = "That's more than the tank holds (\(u.volumeText(fuel.tank.capacityLiters)))."
            } catch FuelTank.FillUpError.firstMustBeFull {
                error = "The first fill-up has to be a full one, so the app knows where it starts."
            } catch {
                self.error = "The odometer is lower than at the last fill-up."
            }
        case .odometer:
            guard let odo else { error = "Enter the odometer."; return }
            if fuel.updateOdometer(km: u.km(odo)) { dismiss() } else {
                error = "That's lower than an earlier odometer reading, or much higher than one. Check the number."
            }
        case .capacity, .car:
            guard let v = number(amount), (20...120).contains(u.liters(v)) else { error = "That doesn't look like a tank size."; return }
            fuel.setCapacity(liters: u.liters(v))
            dismiss()
        }
    }
}
