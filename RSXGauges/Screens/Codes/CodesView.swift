import DipstickDesign
import OBDKit
import SwiftUI

/// Read codes, understand them, and clear them (with a warning). For when the car is parked.
struct CodesView: View {
    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings
    @State private var snapshot: DiagnosticsSnapshot?
    @State private var reading = false
    @State private var errorText: String?
    @State private var confirmingClear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader("Codes")
                ConnectionStatusView(state: store.state, isSimulated: store.isSimulated, isGuest: store.isGuestCar)

                Button { Task { await read() } } label: {
                    if reading {
                        HStack(spacing: 12) { ProgressView(); Text("Reading…") }
                    } else {
                        Label(snapshot == nil ? "Read codes" : "Read again", systemImage: "magnifyingglass")
                    }
                }
                .buttonStyle(BigActionButtonStyle())
                .disabled(!store.isLive || reading)

                if !store.isLive && snapshot == nil {
                    Text("Connect to the car with the ignition on to read codes.")
                        .font(.dipstick(13, relativeTo: .body))
                        .foregroundStyle(Theme.muted)
                }
                if let errorText {
                    StatusLine(status: .alert, text: errorText)
                }

                if let snapshot {
                    lampStatus(snapshot)
                    codeSection("Stored", codes: snapshot.stored, empty: "No stored codes.")
                    codeSection("Pending", codes: snapshot.pending,
                                empty: "No pending codes.",
                                footnote: "Pending codes are faults seen once. They become stored (and light the lamp) if they happen again.")
                    freezeFrameSection(snapshot.freezeFrame)
                    readinessSection(snapshot.monitorStatus)
                    Text("Read at \(snapshot.readAt.formatted(date: .omitted, time: .shortened))")
                        .font(.dipstick(12, relativeTo: .caption))
                        .foregroundStyle(Theme.faint)

                    Button(role: .destructive) { confirmingClear = true } label: {
                        Label("Clear codes", systemImage: "trash")
                    }
                    .buttonStyle(DestructiveButtonStyle())
                    .disabled(!store.isLive || (snapshot.stored.isEmpty && snapshot.pending.isEmpty))
                    .padding(.top, 8)
                }
            }
            .padding(16)
        }
        .dipstickScreen()
        .sheet(isPresented: $confirmingClear) {
            ClearCodesSheet { await clear() }
                .presentationDetents([.large])
        }
    }

    private func read() async {
        reading = true
        errorText = nil
        defer { reading = false }
        do {
            snapshot = try await store.readDiagnostics()
        } catch {
            errorText = "Couldn't read codes: \(error)"
        }
    }

    private func clear() async {
        do {
            try await store.clearCodes(ClearCodesConfirmation())
            await read()
        } catch {
            errorText = "Couldn't clear codes: \(error)"
        }
    }

    // MARK: Sections

    private func lampStatus(_ s: DiagnosticsSnapshot) -> some View {
        Group {
            if let m = s.monitorStatus {
                if m.milOn {
                    StatusLine(status: .alert,
                               text: "Check-engine lamp ON · \(m.storedCodeCount) stored code\(m.storedCodeCount == 1 ? "" : "s")",
                               icon: "engine.combustion.fill")
                } else {
                    StatusLine(status: .ok, text: "Check-engine lamp off", icon: "engine.combustion")
                }
            } else {
                StatusLine(status: .caution, text: "Check-engine lamp state not reported")
            }
        }
    }

    @ViewBuilder
    private func codeSection(_ title: String, codes: [DTC], empty: String, footnote: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title) { CountBadge(count: codes.count) }
            if codes.isEmpty {
                Text(empty)
                    .font(.dipstick(14, relativeTo: .body))
                    .foregroundStyle(Theme.muted)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panel()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(codes.enumerated()), id: \.element) { index, code in
                        if index > 0 { FormDivider() }
                        CodeRow(code: code, kind: title)
                    }
                }
                .panel()
            }
            if let footnote {
                Text(footnote).font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.faint)
            }
        }
    }

    @ViewBuilder
    private func freezeFrameSection(_ frame: FreezeFrame?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Freeze frame")
            if let frame, let trigger = frame.triggerCode {
                VStack(spacing: 0) {
                    FormRow("Stored by") {
                        Text(trigger.code).font(.readout(16, relativeTo: .body)).foregroundStyle(Theme.accent)
                    }
                    ForEach(frame.readings, id: \.pid) { reading in
                        FormDivider()
                        FormRow(PIDRegistry.definition(for: reading.pid)?.name ?? String(format: "PID %02X", reading.pid)) {
                            Text(freezeValue(reading))
                                .font(reading.value.primary == nil ? .dipstick(14, relativeTo: .body)
                                                                   : .readout(15, relativeTo: .body))
                                .foregroundStyle(Theme.text)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
                .panel()
                Text("The engine's readings at the moment the code was stored.")
                    .font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.faint)
            } else {
                Text("No freeze frame stored.")
                    .font(.dipstick(14, relativeTo: .body)).foregroundStyle(Theme.muted)
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).panel()
            }
        }
    }

    private func freezeValue(_ reading: Reading) -> String {
        let item = GaugeItem.pid(reading.pid)
        switch reading.value {
        case .fuelSystem(let s): return s.system1.description
        case .text(let t): return t
        default:
            guard let n = reading.value.primary else { return "--" }
            return item.text(native: n, settings.units) + " " + item.unitSymbol(settings.units)
        }
    }

    @ViewBuilder
    private func readinessSection(_ status: MonitorStatus?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let status {
                let available = status.availableMonitors
                let incomplete = status.incompleteMonitors.count
                SectionTitle("Readiness monitors") {
                    Text("\(available.count - incomplete) of \(available.count) ready")
                        .font(.dipstick(12, relativeTo: .caption))
                        .foregroundStyle(Theme.muted)
                }
                VStack(spacing: 0) {
                    ForEach(Array(available.enumerated()), id: \.element.id) { index, monitor in
                        if index > 0 { FormDivider() }
                        FormRow(monitor.name, subtitle: monitor.continuous ? "Runs continuously" : nil) {
                            if monitor.complete {
                                StatusLine(status: .ok, text: "Ready")
                            } else {
                                StatusLine(status: .caution, text: "Not ready")
                            }
                        }
                    }
                }
                .panel()
                Text("Monitors are the car's self-tests. Smog checks need them ready; after clearing codes they take a few days of mixed driving to finish.")
                    .font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                SectionTitle("Readiness monitors")
                Text("Not reported.").font(.dipstick(14, relativeTo: .body)).foregroundStyle(Theme.muted)
            }
        }
    }
}

/// Small count next to a section title.
private struct CountBadge: View {
    let count: Int
    var body: some View {
        Text("\(count)")
            .font(.readout(13, relativeTo: .caption))
            .foregroundStyle(count > 0 ? Theme.accent : Theme.faint)
    }
}

/// One code: code number, plain-English meaning, expandable likely causes, a note, and export.
private struct CodeRow: View {
    let code: DTC
    let kind: String
    @EnvironmentObject private var notes: CodeNotes
    @State private var expanded = false
    @State private var noteText = ""

    var body: some View {
        let info = DTCDatabase.shared.info(for: code)
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(code.code)
                        .font(.readout(18, relativeTo: .body))
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(info.description)
                            .font(.dipstick(14, relativeTo: .body))
                            .foregroundStyle(Theme.text)
                            .multilineTextAlignment(.leading)
                        if info.confidence != .high {
                            Text(info.confidence == .medium ? "Honda-specific: confirm in the service manual"
                                                            : "Not in the code table; category only")
                                .font(.dipstick(11, relativeTo: .caption))
                                .foregroundStyle(Theme.faint)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Hides likely causes" : "Shows likely causes and notes")

            if expanded {
                if !info.likelyCauses.isEmpty {
                    SmallCapsLabel("Likely causes")
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(info.likelyCauses, id: \.self) { cause in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("•").foregroundStyle(Theme.faint)
                                Text(cause).foregroundStyle(Theme.muted)
                            }
                            .font(.dipstick(13, relativeTo: .body))
                        }
                    }
                    Text("Common causes, not a diagnosis.")
                        .font(.dipstick(11, relativeTo: .caption)).foregroundStyle(Theme.faint)
                }
                SmallCapsLabel("Note")
                TextField("Add a note", text: $noteText, axis: .vertical)
                    .font(.dipstick(14, relativeTo: .body))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1...4)
                    .padding(10)
                    .panel(radius: Theme.Radius.field, border: Theme.controlSmallBorder)
                    .onChange(of: noteText) { notes.setNote($0, for: code.code) }
                ShareLink(item: dipstickText(info)) {
                    Label("Log this to Dipstick", systemImage: "square.and.arrow.up")
                        .font(.dipstick(13, .semibold, relativeTo: .subheadline))
                }
                .tint(Theme.accentText)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .onAppear { noteText = notes.note(for: code.code) }
    }

    /// v1 Dipstick integration is export-only: a text summary through the share sheet.
    private func dipstickText(_ info: DTCInfo) -> String {
        var lines = ["RSX trouble code \(code.code) (\(kind.lowercased()))", info.description,
                     "Read \(Date().formatted(date: .abbreviated, time: .shortened))"]
        let note = notes.note(for: code.code)
        if !note.isEmpty { lines.append("Note: \(note)") }
        return lines.joined(separator: "\n")
    }
}

/// Red outlined full-width button for destructive actions.
struct DestructiveButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.dipstick(16, .semibold, relativeTo: .headline))
            .tracking(2)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, minHeight: 56)
            .foregroundStyle(Theme.red)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.button)
                .fill(configuration.isPressed ? Theme.redPillFill : Theme.controlFill))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).strokeBorder(Theme.red, lineWidth: 1.5))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// The confirmation sheet. Clearing is the only thing the app ever writes to the car.
struct ClearCodesSheet: View {
    let onConfirm: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var understood = false
    @State private var clearing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.red)
                    Text("CLEAR TROUBLE CODES?")
                        .font(.dipstick(17, .semibold, relativeTo: .headline))
                        .tracking(2)
                        .foregroundStyle(Theme.text)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: 12) {
                    point("trash", "Erases stored and pending codes and the freeze frame.")
                    point("engine.combustion", "Turns off the check-engine lamp. If the fault is still there, it comes back.")
                    point("checklist.unchecked", "Resets every readiness monitor. The car may not pass smog until it re-learns, which takes a drive cycle: usually a few days of mixed city and highway driving.")
                    point("wrench.and.screwdriver", "Doesn't fix anything. Note the codes first (they're on the previous screen).")
                }
                .padding(16)
                .panel()

                Toggle(isOn: $understood) {
                    Text("I understand the readiness monitors will reset")
                        .font(.dipstick(14, relativeTo: .body))
                        .foregroundStyle(Theme.text)
                }
                .tint(Theme.red)

                Button(role: .destructive) {
                    clearing = true
                    Task {
                        await onConfirm()
                        clearing = false
                        dismiss()
                    }
                } label: {
                    if clearing { ProgressView().tint(.white) } else { Text("Clear codes") }
                }
                .buttonStyle(RedFillButtonStyle())
                .disabled(!understood || clearing)

                Button("Cancel") { dismiss() }
                    .buttonStyle(SmallControlButtonStyle())
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
        }
        .background(Theme.ground.ignoresSafeArea())
        .interactiveDismissDisabled(clearing)
    }

    private func point(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 20)
            Text(text).font(.dipstick(14, relativeTo: .body)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct RedFillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.dipstick(16, .semibold, relativeTo: .headline))
            .tracking(2)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, minHeight: 60)
            .foregroundStyle(.white)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.button)
                .fill(Theme.red.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.3)))
    }
}
