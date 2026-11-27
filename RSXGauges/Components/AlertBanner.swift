import DipstickDesign
import OBDKit
import SwiftUI

/// Active alerts as pill banners at the top of every screen, Drive included (spec 3.4):
/// icon + text, never color alone. Tap one to hide it until it clears or gets worse.
struct AlertBannerStack: View {
    @EnvironmentObject private var alerts: AlertCenter
    /// Drive: smaller, centered, and no more than two at once so the gauges stay readable.
    var compact = false

    var body: some View {
        VStack(spacing: 6) {
            ForEach(alerts.banners.prefix(compact ? 2 : 3)) { banner in
                AlertBannerView(banner: banner, compact: compact)
                    .onTapGesture { withAnimation { alerts.acknowledge(banner) } }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, compact ? 0 : 16)
        .padding(.top, compact ? 6 : 4)
        .frame(maxWidth: compact ? 420 : .infinity)
        .animation(.easeInOut(duration: 0.25), value: alerts.banners)
    }
}

struct AlertBannerView: View {
    let banner: AlertBannerModel
    var compact = false

    private var isAlert: Bool { banner.level == .alert }
    /// On Drive (Cluster theme) everything is red on black like the real cluster; caution and
    /// alert differ by icon and the CAUTION/ALERT tag. Elsewhere, Dipstick amber and red.
    private var color: Color { compact ? ClusterTheme.red : (isAlert ? Theme.red : Theme.amber) }
    private var fill: Color { compact ? .black : (isAlert ? Theme.redPillFill : Theme.amberPillFill) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: banner.icon)
                .font(.system(size: compact ? 15 : 17, weight: .bold))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(banner.title.uppercased())
                    .font(.dipstick(compact ? 13 : 14, .semibold, relativeTo: .headline))
                    .tracking(1.2)
                    .foregroundStyle(color)
                Text(banner.detail)
                    .font(.dipstick(compact ? 11 : 12, relativeTo: .caption))
                    .foregroundStyle(compact ? ClusterTheme.red.opacity(0.8) : Theme.text)
                    .lineLimit(compact ? 1 : 2)
            }
            Spacer(minLength: 0)
            Text(isAlert ? "ALERT" : "CAUTION")
                .font(.dipstick(9, .semibold, relativeTo: .caption2))
                .tracking(1.4)
                .foregroundStyle(color)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .overlay(Capsule().strokeBorder(color, lineWidth: 1))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, compact ? 7 : 10)
        .background(Capsule().fill(fill))
        .overlay(Capsule().strokeBorder(color.opacity(0.7), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(isAlert ? "Alert" : "Caution"): \(banner.title), \(banner.detail)")
        .accessibilityHint("Double tap to hide until it clears")
        .accessibilityAddTraits(.isButton)
    }
}
