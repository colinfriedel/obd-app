import DipstickDesign
import OBDKit
import SwiftUI

/// Customizable grid of any supported items, with saved layouts and a polling-budget meter.
struct LiveView: View {
    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var layouts: LayoutStore
    @EnvironmentObject private var alerts: AlertCenter
    @State private var editing = false
    @State private var detail: GaugeItem?

    private var items: [LiveItem] { layouts.selected.items.filter { store.isSupported($0.item) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ScreenHeader("Live") {
                    Button("Edit") { editing = true }.buttonStyle(SmallControlButtonStyle())
                }
                ConnectionStatusView(state: store.state, isSimulated: store.isSimulated, isGuest: store.isGuestCar)
                chips
                BudgetMeter(budget: store.budget, itemCount: items.count)
                if items.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                        ForEach(items) { live in
                            Button { detail = live.item } label: {
                                ItemTile(value: ItemValue(live.item, store: store, prefs: settings.units, alerts: alerts),
                                         style: live.item.isNumeric ? live.style : .tile,
                                         showsRate: true, now: store.now)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                let hidden = layouts.selected.items.count - items.count
                if hidden > 0 {
                    Text("\(hidden) item\(hidden == 1 ? "" : "s") in this layout aren't supported by the car and are hidden.")
                        .font(.dipstick(12, relativeTo: .caption))
                        .foregroundStyle(Theme.faint)
                }
            }
            .padding(16)
        }
        .dipstickScreen()
        .onAppear(perform: pushDemand)
        .onChange(of: layouts.selected) { _ in pushDemand() }
        .onChange(of: store.supported) { _ in pushDemand() }
        .onDisappear { store.clearDemand(for: "live") }
        .sheet(isPresented: $editing) { LiveEditSheet() }
        .sheet(item: $detail) { ItemDetailSheet(item: $0).presentationDetents([.medium, .large]) }
    }

    private func pushDemand() {
        store.setDemand(items.map(\.item), for: "live")
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(layouts.layouts) { layout in
                    ChipButton(title: layout.name, isSelected: layout.id == layouts.selectedID) {
                        layouts.selectedID = layout.id
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text("This layout is empty.")
                .font(.dipstick(15, .semibold, relativeTo: .headline))
                .foregroundStyle(Theme.text)
            Button { editing = true } label: { Label("Add items", systemImage: "plus") }
                .buttonStyle(BigActionButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }
}

/// "5.4 of ~7 requests/sec" with a bar; warns when the layout asks for more than the K-line can give.
struct BudgetMeter: View {
    let budget: PollBudget?
    let itemCount: Int

    var body: some View {
        let requested = budget?.requested ?? 0
        let capacity = budget?.capacity ?? PollScheduler.defaultCapacity
        let over = requested > capacity
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SmallCapsLabel("Polling budget")
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    MonoNumber(text: String(format: "%.1f", requested), size: 16, color: over ? Theme.amber : Theme.text)
                    Text("of ~\(String(format: "%.0f", capacity)) requests/sec")
                        .font(.dipstick(12, relativeTo: .caption))
                        .foregroundStyle(Theme.muted)
                }
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.divider)
                    Capsule()
                        .fill(over ? Theme.amber : Theme.accent)
                        .frame(width: proxy.size.width * min(1, capacity > 0 ? requested / capacity : 0))
                }
            }
            .frame(height: 6)
            if over {
                StatusLine(status: .caution, text: "Over budget: every item will update less often than asked.")
            } else if itemCount > LayoutStore.recommendedMaxItems {
                StatusLine(status: .caution, text: "More than \(LayoutStore.recommendedMaxItems) items: expect slower updates.")
            }
        }
        .padding(12)
        .panel(radius: Theme.Radius.tile)
        .accessibilityElement(children: .combine)
    }
}

/// Add, remove, reorder items; choose each item's style; rename or delete the layout.
struct LiveEditSheet: View {
    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var layouts: LayoutStore
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var newLayoutName = ""
    @State private var creatingLayout = false
    @State private var pendingAdd: GaugeItem?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Layout name", text: $layouts.selected.name)
                        .font(.dipstick(15, relativeTo: .body))
                } header: { SmallCapsLabel("Name") }

                Section {
                    ForEach($layouts.selected.items) { $live in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(live.item.name).font(.dipstick(15, relativeTo: .body)).foregroundStyle(Theme.text)
                                if !store.isSupported(live.item) {
                                    Text("Not supported by the car").font(.dipstick(11, relativeTo: .caption)).foregroundStyle(Theme.faint)
                                }
                            }
                            Spacer()
                            if live.item.isNumeric {
                                Picker("Style", selection: $live.style) {
                                    ForEach(TileStyle.allCases) { Text($0.title).tag($0) }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                            }
                        }
                    }
                    .onMove { layouts.selected.items.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { layouts.selected.items.remove(atOffsets: $0) }
                    Button { adding = true } label: { Label("Add item", systemImage: "plus") }
                } header: {
                    SmallCapsLabel("Items")
                } footer: {
                    Text("K-line manages about 6-8 requests per second, shared by every item. Keep a layout to about \(LayoutStore.recommendedMaxItems) items. Units are set in Settings.")
                        .font(.dipstick(12, relativeTo: .caption))
                }

                Section {
                    Button("New layout…") { creatingLayout = true }
                    Button("Delete this layout", role: .destructive) { layouts.deleteSelected() }
                        .disabled(layouts.layouts.count < 2)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground.ignoresSafeArea())
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Edit layout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $adding) { addSheet }
            .alert("New layout", isPresented: $creatingLayout) {
                TextField("Name", text: $newLayoutName)
                Button("Create") {
                    layouts.addLayout(named: newLayoutName.isEmpty ? "Layout \(layouts.layouts.count + 1)" : newLayoutName)
                    newLayoutName = ""
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Over the polling budget", isPresented: Binding(get: { pendingAdd != nil }, set: { if !$0 { pendingAdd = nil } })) {
                Button("Add anyway") { if let item = pendingAdd { add(item) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This layout would ask for more than the ~7 requests per second the K-line manages. Every item will update less often.")
            }
        }
    }

    private var addSheet: some View {
        let existing = Set(layouts.selected.items.map(\.item))
        let candidates = GaugeItem.available(supported: store.supported).filter { !existing.contains($0) }
        return NavigationStack {
            List(candidates) { item in
                Button {
                    adding = false
                    let wouldBe = layouts.selected.items.map(\.item) + [item]
                    if store.wouldExceedBudget(with: wouldBe) { pendingAdd = item } else { add(item) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.dipstick(15, relativeTo: .body)).foregroundStyle(Theme.text)
                        Text(String(format: "~%.1f requests/sec", item.nominalRate) + (item == .battery ? " · from the adapter, free" : ""))
                            .font(.dipstick(11, relativeTo: .caption)).foregroundStyle(Theme.faint)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Add item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { adding = false } } }
            .overlay {
                if store.supported.isEmpty {
                    Text("Connect to the car to see which items it supports.")
                        .font(.dipstick(13, relativeTo: .body)).foregroundStyle(Theme.muted).padding()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func add(_ item: GaugeItem) {
        layouts.selected.items.append(LiveItem(item: item, style: item.isNumeric ? .tile : .tile))
        pendingAdd = nil
    }
}
