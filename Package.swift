// swift-tools-version:5.9
// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import PackageDescription

let package = Package(
    name: "EditorsKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "EditorsKit", targets: ["EditorsKit"])
    ],
    targets: [
        .target(name: "EditorsKit"),
        .testTarget(name: "EditorsKitTests", dependencies: ["EditorsKit"])
    ]
)
