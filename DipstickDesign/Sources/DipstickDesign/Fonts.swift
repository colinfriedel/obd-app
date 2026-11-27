//
//  Fonts.swift
//  DipstickDesign
//

import CoreText
import Foundation
import UIKit

/// Registers the bundled fonts (Chakra Petch Medium/SemiBold, Share Tech Mono).
///
/// Dipstick lists them under `UIAppFonts` in its Info.plist, which only works for
/// fonts in the main bundle. A package's fonts live in its own resource bundle, so
/// apps call `DipstickFonts.register()` once at launch instead (e.g. in `App.init`).
/// Both fonts are under the SIL Open Font License (see Resources/Fonts/LICENSE.md).
public enum DipstickFonts {
    public static let postScriptNames = ["ChakraPetch-Medium", "ChakraPetch-SemiBold", "ShareTechMono-Regular"]

    nonisolated(unsafe) private static var registered = false

    /// Safe to call more than once.
    @discardableResult
    public static func register() -> Bool {
        if registered { return true }
        let urls = Bundle.module.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        for url in urls {
            var error: Unmanaged<CFError>?
            // Already-registered fonts report an error; the font is still usable.
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
        }
        registered = postScriptNames.allSatisfy { UIFont(name: $0, size: 12) != nil }
        return registered
    }
}
