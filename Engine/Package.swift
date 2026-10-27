// swift-tools-version:5.9
// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import PackageDescription

// EditorsKit on the engine, which build.sh builds into build/EOEngine.xcframework
let package = Package(
    name: "EditorsEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "EditorsEngine", targets: ["EditorsEngine"])
    ],
    dependencies: [
        .package(name: "EditorsKit", path: "..")
    ],
    targets: [
        .binaryTarget(name: "EOEngine", path: "build/EOEngine.xcframework"),
        .target(name: "EditorsEngine", dependencies: [.product(name: "EditorsKit", package: "EditorsKit"), "EOEngine"]),
        .testTarget(name: "EditorsEngineTests", dependencies: ["EditorsEngine"])
    ]
)
