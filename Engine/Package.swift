// swift-tools-version:5.9
// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import PackageDescription

// EditorsKit on the engine, which build.sh builds into build/EOEngine.xcframework, and the editors' UI.
// On iOS, core's libraries are frameworks the app embeds: when build.sh made build/core/*.xcframework,
// the package uses them, and the tests run on the resources it copied into TestData if it did (a
// device can't read the Mac's runtime directory). Checks for files, as Xcode doesn't pass the
// environment to manifests; SwiftPM caches the manifest, so touch it after building them.
let coreFrameworks = ["DjVuFile", "DocxRenderer", "EpubFile", "Fb2File", "HWPFile", "HtmlFile2", "IWorkFile",
                      "OFDFile", "PdfFile", "StarMathConverter", "UnicodeConverter", "XpsFile", "doctrenderer",
                      "graphics", "kernel", "kernel_network", "ooxmlsignature", "x2t"]
func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: "\(Context.packageDirectory)/\(path)") }
let withCoreFrameworks = exists("build/core")

let package = Package(
    name: "EditorsEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "EditorsEngine", targets: ["EditorsEngine"]),
        .library(name: "EditorsUI", targets: ["EditorsUI"])
    ],
    dependencies: [
        .package(name: "EditorsKit", path: "..")
    ],
    targets: [
        .binaryTarget(name: "EOEngine", path: "build/EOEngine.xcframework"),
        .target(name: "EditorsEngine", dependencies: [.product(name: "EditorsKit", package: "EditorsKit"), "EOEngine"]
            + (withCoreFrameworks ? coreFrameworks.map { .target(name: $0, condition: .when(platforms: [.iOS])) } : [])),
        // UIKit, iOS only: its sources are empty on macOS
        .target(name: "EditorsUI", dependencies: ["EditorsEngine"]),
        .testTarget(name: "EditorsEngineTests", dependencies: ["EditorsEngine"],
                    resources: exists("Tests/EditorsEngineTests/TestData") ? [.copy("TestData")] : [])
    ] + (withCoreFrameworks ? coreFrameworks.map { .binaryTarget(name: $0, path: "build/core/\($0).xcframework") } : [])
)
