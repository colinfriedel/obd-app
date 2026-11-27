import SwiftUI
import Testing
import UIKit
@testable import DipstickDesign

@Suite struct DipstickDesignTests {
    @Test func fontsRegisterFromPackageBundle() {
        #expect(DipstickFonts.register())
        for name in DipstickFonts.postScriptNames {
            #expect(UIFont(name: name, size: 12) != nil, "\(name)")
        }
        #expect(DipstickFonts.register())   // idempotent
    }

    @Test func colorHexParsing() {
        #expect(Color(hexString: "#FF6A2B") != nil)
        #expect(Color(hexString: "ff6a2b") != nil)
        #expect(Color(hexString: "#FFF") == nil)
    }

    @Test func panelRowPositions() {
        #expect(PanelRowPosition.of(0, count: 1) == .only)
        #expect(PanelRowPosition.of(0, count: 3) == .first)
        #expect(PanelRowPosition.of(1, count: 3) == .middle)
        #expect(PanelRowPosition.of(2, count: 3) == .last)
    }

    /// Renders every public component, dark and light, to PNGs so they can be checked by eye.
    /// Set GALLERY_DIR to choose where they go (defaults to the temp directory).
    @Test func renderGallery() throws {
        DipstickFonts.register()
        let dir = ProcessInfo.processInfo.environment["GALLERY_DIR"]
            .map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        for scheme in [ColorScheme.dark, .light] {
            let content = Gallery()
                .frame(width: 390)
                .background(Theme.ground)
                .environment(\.colorScheme, scheme)   // after the background, so it is themed too
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let png = try #require(renderer.uiImage?.pngData())
            try png.write(to: dir.appendingPathComponent("dipstick-design-\(scheme == .dark ? "dark" : "light").png"))
        }
    }
}

private struct Row: Identifiable {
    let id: String
    let value: String
}

private struct Gallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Gauges") { Text("trailing").font(.dipstick(12)).foregroundStyle(Theme.muted) }
            HStack(spacing: 20) {
                MPGGauge(mpg: 27.4, size: 120)
                MPGGauge(mpg: nil, size: 120)
                VStack(alignment: .leading, spacing: 8) {
                    OdometerView(miles: 183_204)
                    MPGReadout(value: 26.7)
                    MonoNumber(text: "14.2", size: 34)
                }
            }
            TileRow {
                ReadoutTile("Coolant") { MonoNumber(text: "195", size: 30) }
                ReadoutTile("Battery", highlighted: true) { MonoNumber(text: "14.1", size: 30, color: Theme.accent) }
            }
            PanelList([Row(id: "Stored", value: "P0420"), Row(id: "Pending", value: "P0141")]) { row in
                HStack {
                    SmallCapsLabel(row.id)
                    Spacer()
                    MonoNumber(text: row.value, size: 18, color: Theme.accent)
                }
            }
            HStack(spacing: 10) {
                StatusLine(status: .ok, text: "Connected · ISO 14230", icon: "dot.radiowaves.left.and.right")
                StatusLine(status: .caution, text: "Stale")
                StatusLine(status: .alert, text: "Disconnected")
                CountPill(count: 2, noun: "alert", phrase: "active")
            }
            HStack {
                ChipButton(title: "Trip", isSelected: true) {}
                ChipButton(title: "Warm-up", isSelected: false) {}
                CarChip(colorHex: "#C8102E")
                Button("Edit") {}.buttonStyle(SmallControlButtonStyle())
            }
            Button {} label: { Label("Read codes", systemImage: "magnifyingglass") }
                .buttonStyle(BigActionButtonStyle())
            Button("Save") {}.buttonStyle(PrimaryButtonStyle())
            FormRow("Units", subtitle: "Display units") { Text("°F · mph").font(.dipstick(14)) }
                .panel()
        }
        .padding(16)
    }
}
