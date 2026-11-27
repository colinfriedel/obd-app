// swift-tools-version: 6.2
import PackageDescription

// Dipstick's design system (Theme, components, gauge, form fields, fonts),
// copied from Dipstick/Design and made public so the RSX gauge app can reuse it.
// Like the Dipstick app target, everything defaults to the main actor.
let package = Package(
    name: "DipstickDesign",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "DipstickDesign", targets: ["DipstickDesign"]),
    ],
    targets: [
        .target(
            name: "DipstickDesign",
            resources: [.process("Resources")],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "DipstickDesignTests",
            dependencies: ["DipstickDesign"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
    ]
)
