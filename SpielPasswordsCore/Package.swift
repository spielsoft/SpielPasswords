// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "SpielPasswordsCore",
    platforms: [
        .macOS(.v26),
        .iOS(.v26),
    ],
    products: [
        .library(name: "SpielPasswordsCore", targets: ["SpielPasswordsCore"]),
    ],
    targets: [
        .target(name: "SpielPasswordsCore"),
        .testTarget(
            name: "SpielPasswordsCoreTests",
            dependencies: ["SpielPasswordsCore"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
