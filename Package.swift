// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "Wieldesk",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "wieldesk", targets: ["WieldeskApp"])
    ],
    dependencies: [
        // Vendored: see Vendor/royalvnc/PATCHES.md.
        .package(path: "Vendor/royalvnc"),
        // Pinned exactly: scripts/generate-third-party-notices.sh writes the
        // notices for this version.
        .package(url: "https://github.com/jpsim/Yams.git", exact: "6.4.1")
    ],
    targets: [
        // Decision logic and the protocol-neutral session interface. No AppKit
        // and no remote desktop library.
        .target(name: "WieldeskCore", dependencies: ["Yams"]),
        .target(
            name: "WieldeskVNC",
            dependencies: [
                "WieldeskCore",
                .product(name: "RoyalVNCKit", package: "royalvnc")
            ]
        ),
        .executableTarget(
            name: "WieldeskApp",
            dependencies: ["WieldeskCore", "WieldeskVNC"]
        ),
        .testTarget(name: "WieldeskCoreTests", dependencies: ["WieldeskCore"]),
        .testTarget(
            name: "WieldeskVNCTests",
            dependencies: [
                "WieldeskVNC",
                .product(name: "RoyalVNCKit", package: "royalvnc")
            ]
        )
    ]
)
