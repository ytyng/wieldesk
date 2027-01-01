// swift-tools-version: 6.0

// Wieldesk's manifest for the vendored RoyalVNCKit. See PATCHES.md.

import PackageDescription

let package = Package(
    name: "royalvnc",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "RoyalVNCKit", targets: ["RoyalVNCKit"])
    ],
    dependencies: [
        // Pinned exactly: scripts/generate-third-party-notices.sh writes the
        // notices for this version.
        .package(url: "https://github.com/krzyzanowskim/CryptoSwift.git", exact: "1.9.0")
    ],
    targets: [
        .target(name: "RoyalVNCKitC"),
        .target(name: "d3des"),
        .target(name: "Z", linkerSettings: [.linkedLibrary("z")]),
        .target(
            name: "RoyalVNCKit",
            dependencies: [
                "RoyalVNCKitC",
                "d3des",
                "Z",
                .product(name: "CryptoSwift", package: "CryptoSwift")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5),
                // The sources use @_implementationOnly imports, which are only
                // sound with library evolution. SwiftPM accepts unsafe flags
                // here because this is a local package.
                .unsafeFlags(["-enable-library-evolution"])
            ]
        )
    ]
)
