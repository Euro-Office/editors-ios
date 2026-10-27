// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// The fill of shapes and slide backgrounds (`EditorSession.setFill`). Colors are "RRGGBB" or
/// theme colors (see `ThemeColors`); the ones `EditorSession.fill` reports are "RRGGBB".
public enum ShapeFill: Equatable, Decodable {
    case none
    case solid(color: String)
    /// Linear at `angle` degrees (0 left to right, 90 top to bottom) or `radial` from the middle.
    case gradient(stops: [GradientStop], angle: Int = 0, radial: Bool = false)
    /// `pattern` is an index in `FillResources.patterns`.
    case pattern(pattern: Int, foreground: String, background: String)
    /// `texture` is an index in `FillResources.textures`.
    case texture(texture: Int)
    /// A picture in the document's images directory (`EditorSession.imagesDirectory`), `width` x
    /// `height` pixels, stretched or `tile`d. Reported fills have no `name` and size.
    case picture(name: String = "", width: Int = 0, height: Int = 0, tile: Bool = false)

    var json: JSON.Object {
        switch self {
        case .none: return ["type": "none"]
        case let .solid(color): return ["type": "solid", "color": color]
        case let .gradient(stops, angle, radial):
            return ["type": "gradient", "angle": angle, "radial": radial,
                    "stops": stops.map { ["color": $0.color, "position": $0.position] as JSON.Object }]
        case let .pattern(pattern, foreground, background):
            return ["type": "pattern", "pattern": pattern, "foreground": foreground, "background": background]
        case let .texture(texture): return ["type": "texture", "texture": texture]
        case let .picture(name, width, height, tile):
            return ["type": "picture", "picture": name, "width": width, "height": height, "tile": tile]
        }
    }

    public func toJson() -> String { JSON.string(json) }

    /// A fill from the engine's JSON, nil for "null" (nothing to fill).
    public static func parse(_ json: String) throws -> ShapeFill? {
        if json == "null" || json.isEmpty { return nil }
        return try JSON.decode(ShapeFill.self, json)
    }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        switch json.optString("type") {
        case "solid": self = .solid(color: json.optString("color"))
        case "gradient":
            let angle: Double = json.opt("angle", .nan)
            self = .gradient(stops: try json.object("stops") ?? [], angle: angle.isNaN ? 0 : Int(angle.rounded()), radial: json.opt("radial", false))
        case "pattern": self = .pattern(pattern: json.opt("pattern", 0), foreground: json.optString("foreground"), background: json.optString("background"))
        case "texture": self = .texture(texture: json.opt("texture", 0))
        case "picture": self = .picture(tile: json.opt("tile", false))
        default: self = .none
        }
    }
}

/// A gradient's color at `position` percent of its way.
public struct GradientStop: Equatable, Decodable {
    public var color: String, position: Int

    public init(color: String, position: Int) {
        self.color = color; self.position = position
    }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        let position: Double = json.opt("position", .nan)
        self.init(color: json.optString("color"), position: position.isNaN ? 0 : Int(position))
    }
}

/// What fills are made of: `patterns`, each 8 x 8 pixels as 64 "0" (foreground) and "1"
/// (background) by rows, and `textures` as data URLs (PNG).
public struct FillResources: Equatable, Decodable {
    public var patterns: [String], textures: [String]

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        patterns = json.opt("patterns", [])
        textures = json.opt("textures", [])
    }

    public static func parse(_ json: String) throws -> FillResources { try JSON.decode(FillResources.self, json) }
}

/// What fills: the selected shapes or the current slide's background.
public enum FillTarget: String {
    case shape, slide
}

/// The kinds of list presets (`EditorSession.setListPreset`); previews "list-<value>".
public enum ListKind: String, CaseIterable {
    case bullets, numbers, multilevel
}
