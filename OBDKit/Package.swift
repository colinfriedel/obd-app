// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OBDKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "OBDKit", targets: ["OBDKit"]),
    ],
    targets: [
        .target(
            name: "OBDKit",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "OBDKitTests",
            dependencies: ["OBDKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
