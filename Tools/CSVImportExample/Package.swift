// swift-tools-version: 6.2

import PackageDescription

// Example tool: converts a CSV exported from another password manager or a spreadsheet
// into a .spielpasswords file through the core. Runs locally only.
let package = Package(
    name: "CSVImportExample",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "csv-import", targets: ["csv-import"]),
    ],
    dependencies: [
        .package(path: "../../SpielPasswordsCore"),
    ],
    targets: [
        .target(
            name: "CSVImportKit",
            dependencies: [.product(name: "SpielPasswordsCore", package: "SpielPasswordsCore")]
        ),
        .executableTarget(
            name: "csv-import",
            dependencies: ["CSVImportKit"]
        ),
        .testTarget(
            name: "CSVImportKitTests",
            dependencies: [
                "CSVImportKit",
                .product(name: "SpielPasswordsCore", package: "SpielPasswordsCore"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
