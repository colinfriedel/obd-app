import DipstickDesign
import OBDKit
import SwiftUI

/// `StatusLine` variant for the connection: icon + text, never color alone.
/// Demo sessions always carry a DEMO tag so simulated data can't be mistaken for the car.
struct ConnectionStatusView: View {
    let state: ConnectionState
    var isSimulated: Bool
    var isGuest = false
    var cluster = false

    private var content: (tone: StatusTone, icon: String, text: String) {
        switch state {
        case .idle: (.ok, "circle.dashed", "Not connected")
        case .searching: (.ok, "antenna.radiowaves.left.and.right", "Searching for adapter")
        case .connecting(let step): (.ok, "arrow.triangle.2.circlepath", step)
        case .waitingForECU: (.caution, "key", "Waiting for car · ignition on?")
        case .connected(let proto): (.ok, "dot.radiowaves.left.and.right", "Connected · \(proto)")
        case .stale(let proto): (.caution, "clock", "Data stale · \(proto)")
        case .disconnected(let reason): (.alert, "bolt.horizontal.circle", reason == nil ? "Disconnected" : "Disconnected")
        }
    }

    var body: some View {
        let c = content
        HStack(spacing: 8) {
            if cluster {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: c.icon).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(clusterIconColor(c.tone))
                    Text(c.text.uppercased())
                        .font(.dipstick(11, .semibold, relativeTo: .caption))
                        .tracking(1.2)
                        .foregroundStyle(c.tone == .caution ? ClusterTheme.amber : ClusterTheme.red)
                }
                .accessibilityElement(children: .combine)
            } else {
                StatusLine(status: c.tone, text: c.text.uppercased(), icon: c.icon)
            }
            if isSimulated { DemoBadge(cluster: cluster) }
            if isGuest { GuestBadge(cluster: cluster) }
            Spacer(minLength: 0)
        }
    }

    private func clusterIconColor(_ tone: StatusTone) -> Color {
        if case .connected = state { return ClusterTheme.green }
        return tone == .caution ? ClusterTheme.amber : ClusterTheme.red
    }
}

/// Marks simulated data so it's never mistaken for the car.
struct DemoBadge: View {
    var cluster = false

    var body: some View {
        Text("DEMO")
            .font(.dipstick(9, .semibold, relativeTo: .caption2))
            .tracking(1.5)
            .foregroundStyle(cluster ? ClusterTheme.amber : Theme.amber)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 4)
                .strokeBorder(cluster ? ClusterTheme.amber : Theme.amber, lineWidth: 1))
            .accessibilityLabel("Demo mode, simulated data")
    }
}

/// Marks a car other than yours: the Threshold Helper isn't learning from it.
struct GuestBadge: View {
    var cluster = false

    var body: some View {
        let ink = cluster ? ClusterTheme.red.opacity(0.85) : Theme.muted
        Text("GUEST CAR")
            .font(.dipstick(9, .semibold, relativeTo: .caption2))
            .tracking(1.5)
            .foregroundStyle(ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(ink, lineWidth: 1))
            .accessibilityLabel("Guest car: not learning normal ranges from it")
    }
}

/// Drive's status: nothing when connected to the car (gauges only), a DEMO or GUEST CAR tag,
/// and the full status line whenever something needs attention (searching, ignition off,
/// stale data, disconnected).
struct DriveStatus: View {
    let state: ConnectionState
    let isSimulated: Bool
    var isGuest = false
    var cluster = false

    var body: some View {
        if state.isLive {
            if isSimulated { DemoBadge(cluster: cluster) }
            if isGuest { GuestBadge(cluster: cluster) }
        } else {
            ConnectionStatusView(state: state, isSimulated: isSimulated, isGuest: isGuest, cluster: cluster)
        }
    }
}

/// The detail line under the status strip when something needs explaining.
struct ConnectionDetail: View {
    let state: ConnectionState

    var body: some View {
        if case .disconnected(let reason?) = state {
            Text(reason)
                .font(.dipstick(12, relativeTo: .caption))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Screen title in the Dipstick style.
struct ScreenHeader<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.dipstick(22, .semibold, relativeTo: .title2))
                .tracking(2.5)
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
        .padding(.top, 8)
    }
}
