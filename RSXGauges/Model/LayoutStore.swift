import Combine
import Foundation

enum TileStyle: String, Codable, CaseIterable, Identifiable {
    case tile, arc, sparkline
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tile: "Tile"
        case .arc: "Arc gauge"
        case .sparkline: "Sparkline"
        }
    }
}

struct LiveItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var item: GaugeItem
    var style: TileStyle
}

struct LiveLayout: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var items: [LiveItem]
}

/// Saved Live screen layouts ("Trip", "Warm-up", "Diagnostics"), switched with a chip row.
final class LayoutStore: ObservableObject {
    @Published var layouts: [LiveLayout] { didSet { save() } }
    @Published var selectedID: UUID { didSet { save() } }

    private let defaults: UserDefaults
    private static let key = "liveLayouts.v1"

    /// Keep each screen to about 6 live items: K-line shares ~6-8 requests/sec across all of them.
    static let recommendedMaxItems = 6

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(Saved.self, from: data), !saved.layouts.isEmpty {
            layouts = saved.layouts
            selectedID = saved.layouts.contains { $0.id == saved.selectedID } ? saved.selectedID : saved.layouts[0].id
        } else {
            let defaults = Self.defaultLayouts
            layouts = defaults
            selectedID = defaults[0].id
        }
    }

    var selected: LiveLayout {
        get { layouts.first { $0.id == selectedID } ?? layouts[0] }
        set {
            if let i = layouts.firstIndex(where: { $0.id == newValue.id }) { layouts[i] = newValue }
        }
    }

    func addLayout(named name: String) {
        let layout = LiveLayout(name: name, items: [])
        layouts.append(layout)
        selectedID = layout.id
    }

    func deleteSelected() {
        guard layouts.count > 1 else { return }
        layouts.removeAll { $0.id == selectedID }
        selectedID = layouts[0].id
    }

    // MARK: Export / import (Settings > Layouts)

    func exportData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Saved(layouts: layouts, selectedID: selectedID))
    }

    func importData(_ data: Data) throws {
        let saved = try JSONDecoder().decode(Saved.self, from: data)
        guard !saved.layouts.isEmpty else { return }
        layouts = saved.layouts
        selectedID = saved.layouts[0].id
    }

    private struct Saved: Codable {
        var layouts: [LiveLayout]
        var selectedID: UUID
    }

    private func save() {
        if let data = try? JSONEncoder().encode(Saved(layouts: layouts, selectedID: selectedID)) {
            defaults.set(data, forKey: Self.key)
        }
    }

    static var defaultLayouts: [LiveLayout] {
        [
            LiveLayout(name: "Trip", items: [
                LiveItem(item: .coolant, style: .arc),
                LiveItem(item: .battery, style: .arc),
                LiveItem(item: .longTermTrim, style: .tile),
                LiveItem(item: .intakeAir, style: .tile),
                LiveItem(item: .shortTermTrim, style: .sparkline),
                LiveItem(item: .o2Downstream, style: .sparkline),
            ]),
            LiveLayout(name: "Warm-up", items: [
                LiveItem(item: .coolant, style: .sparkline),
                LiveItem(item: .fuelSystem, style: .tile),
                LiveItem(item: .intakeAir, style: .tile),
                LiveItem(item: .rpm, style: .tile),
                LiveItem(item: .shortTermTrim, style: .sparkline),
                LiveItem(item: .battery, style: .tile),
            ]),
            LiveLayout(name: "Diagnostics", items: [
                LiveItem(item: .manifoldPressure, style: .tile),
                LiveItem(item: .maf, style: .tile),
                LiveItem(item: .timing, style: .sparkline),
                LiveItem(item: .load, style: .tile),
                LiveItem(item: .o2Downstream, style: .sparkline),
                LiveItem(item: .fuelSystem, style: .tile),
            ]),
        ]
    }
}
