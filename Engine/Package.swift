// swift-tools-version:5.9
// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import PackageDescription

// EditorsKit on the engine, which build.sh builds into build/EOEngine.xcframework.
// On iOS, core's libraries are frameworks the app embeds: with EO_CORE_FRAMEWORKS set, the package
// uses build.sh's build/core/*.xcframework and runs the tests on the resources it copied (a device
// can't read the Mac's runtime directory). An environment variable, as SwiftPM caches the manifest.
let coreFrameworks = ["DjVuFile", "DocxRenderer", "EpubFile", "Fb2File", "HWPFile", "HtmlFile2", "IWorkFile",
                      "OFDFile", "PdfFile", "StarMathConverter", "UnicodeConverter", "XpsFile", "doctrenderer",
                      "graphics", "kernel", "kernel_network", "ooxmlsignature", "x2t"]
let withCoreFrameworks = ProcessInfo.processInfo.environment["EO_CORE_FRAMEWORKS"] != nil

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
        .target(name: "EditorsEngine", dependencies: [.product(name: "EditorsKit", package: "EditorsKit"), "EOEngine"]
            + (withCoreFrameworks ? coreFrameworks.map { .target(name: $0, condition: .when(platforms: [.iOS])) } : [])),
        .testTarget(name: "EditorsEngineTests", dependencies: ["EditorsEngine"],
                    resources: withCoreFrameworks ? [.copy("TestData")] : [])
    ] + (withCoreFrameworks ? coreFrameworks.map { .binaryTarget(name: $0, path: "build/core/\($0).xcframework") } : [])
)
