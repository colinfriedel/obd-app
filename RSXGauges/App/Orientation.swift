import Combine
import CoreMotion
import SwiftUI
import UIKit

/// Lets a screen pin the interface orientation. Drive is landscape, everything else portrait.
/// An app-requested rotation isn't blocked by the phone's orientation lock.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// What the app currently allows; read by UIKit on every rotation.
    static var allowedOrientations: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.allowedOrientations
    }
}

enum Orientation {
    /// Restricts the app to `mask` and rotates the interface to match right away.
    static func lock(_ mask: UIInterfaceOrientationMask) {
        AppDelegate.allowedOrientations = mask
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
        }
    }

    static func landscape() { lock(.landscape) }
    static func portrait() { lock(.portrait) }
}

/// How the phone is physically held, from the accelerometer. Works with orientation lock on,
/// because it reads gravity directly instead of the interface orientation.
///
/// Publishes only clear, settled changes: the phone must be past ~45° toward an orientation for
/// half a second. Lying flat or in-between angles keep the last value, so a phone on the seat or
/// a bump in the road doesn't flip screens.
@MainActor
final class HoldDetector: ObservableObject {
    enum Hold { case portrait, landscape }

    @Published private(set) var hold: Hold?

    private let motion = CMMotionManager()
    private var candidate: Hold?
    private var candidateSince = Date()

    /// Whether this device can detect it (false in the simulator).
    var isAvailable: Bool { motion.isAccelerometerAvailable }

    func start() {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        motion.accelerometerUpdateInterval = 0.2
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let a = data?.acceleration else { return }
            MainActor.assumeIsolated { self?.handle(x: a.x, y: a.y, z: a.z) }
        }
    }

    func stop() {
        motion.stopAccelerometerUpdates()
        candidate = nil
    }

    private func handle(x: Double, y: Double, z: Double) {
        let reading: Hold?
        if abs(z) > 0.8 {
            reading = nil                                   // flat: no opinion
        } else if abs(x) > 0.7, abs(x) > abs(y) {
            reading = .landscape
        } else if abs(y) > 0.7, abs(y) > abs(x) {
            reading = .portrait
        } else {
            reading = nil                                   // in between
        }
        guard let reading else { candidate = nil; return }
        if reading != candidate {
            candidate = reading
            candidateSince = Date()
        } else if reading != hold, Date().timeIntervalSince(candidateSince) >= 0.5 {
            hold = reading
        }
    }
}
