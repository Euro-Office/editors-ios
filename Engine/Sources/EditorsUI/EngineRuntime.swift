// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import Foundation

/// The engine's runtime folder. The app bundles `Runtime/` (DoctRenderer.config, sdkjs, empty,
/// fonts), which is read-only, while the font index holds absolute paths: so the engine runs on a
/// folder in Application Support with links to the bundle's files and the index made there, again
/// when the bundle moved (each install and update) or the app's version changed.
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
                for name in ["DoctRenderer.config", "sdkjs", "empty"] {
                    try fileManager.createSymbolicLink(at: runtime.appendingPathComponent(name),
                                                       withDestinationURL: bundled.appendingPathComponent(name))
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
}
#endif
