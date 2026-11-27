import SwiftUI
import UIKit

/// Lets a screen pin the interface orientation. Drive uses it to stay in landscape
/// even with the phone's orientation lock on (an app-requested rotation isn't blocked by it).
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// What the app currently allows; read by UIKit on every rotation.
    static var allowedOrientations: UIInterfaceOrientationMask = .allButUpsideDown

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

    /// Drive: landscape only.
    static func landscape() { lock(.landscape) }

    /// Everything else: back to portrait, then free to follow the device again.
    static func release() {
        lock(.portrait)
        AppDelegate.allowedOrientations = .allButUpsideDown
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }
}
