// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import Foundation

/// The engine's runtime folder. The app bundles `Runtime/` (DoctRenderer.config, sdkjs, empty,
/// fonts), which is read-only, while the font index holds absolute paths and the engine converts
/// the presentation designs (`sdkjs/slide/themes`) in place: so the engine runs on a folder in
/// Application Support with links to the bundle's files, a copy of the designs and the index made
/// there, again when the bundle moved (each install and update) or the app's version changed.
enum EngineRuntime {

    /// Sets up the runtime and the engine once; call it on the engine thread.
    static let isReady: Bool = {
        let fileManager = FileManager.default
        guard let bundled = Bundle.main.url(forResource: "Runtime", withExtension: nil),
              let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return false }
        let runtime = support.appendingPathComponent("runtime")
        let marker = runtime.appendingPathComponent("marker")
        let info = Bundle.main.infoDictionary ?? [:]
        let current = "\(Bundle.main.bundlePath)\n\(info["CFBundleShortVersionString"] ?? "")\n\(info["CFBundleVersion"] ?? "")"

        if (try? String(contentsOf: marker, encoding: .utf8)) != current {
            try? fileManager.removeItem(at: runtime)
            do {
                try fileManager.createDirectory(at: runtime.appendingPathComponent("fonts"), withIntermediateDirectories: true)
                for name in ["DoctRenderer.config", "empty"] {
                    try fileManager.createSymbolicLink(at: runtime.appendingPathComponent(name),
                                                       withDestinationURL: bundled.appendingPathComponent(name))
                }
                // sdkjs reads the designs at sdkjs/common/../slide/themes: both are folders here
                let sdkjs = bundled.appendingPathComponent("sdkjs"), themes = sdkjs.appendingPathComponent("slide/themes")
                try link(sdkjs, into: runtime.appendingPathComponent("sdkjs"), except: ["common", "slide"])
                try link(sdkjs.appendingPathComponent("common"), into: runtime.appendingPathComponent("sdkjs/common"))
                try link(sdkjs.appendingPathComponent("slide"), into: runtime.appendingPathComponent("sdkjs/slide"), except: ["themes"])
                if fileManager.fileExists(atPath: themes.path) {
                    try fileManager.copyItem(at: themes, to: runtime.appendingPathComponent("sdkjs/slide/themes"))
                }
                EOEngine.generateFontIndex(fontDirectories: [bundled.appendingPathComponent("fonts").path],
                                           into: runtime.appendingPathComponent("fonts").path)
                try current.write(to: marker, atomically: true, encoding: .utf8)
            } catch {
                return false
            }
        }
        return EOEngine.initialize(runtimeDirectory: runtime.path)
    }()

    /// A folder of links to the folder's items
    private static func link(_ folder: URL, into target: URL, except: Set<String> = []) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        for name in try fileManager.contentsOfDirectory(atPath: folder.path) where !except.contains(name) {
            try fileManager.createSymbolicLink(at: target.appendingPathComponent(name), withDestinationURL: folder.appendingPathComponent(name))
        }
    }
}
#endif
