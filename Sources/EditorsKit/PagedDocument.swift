// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Page size in millimeters.
public struct PageSize: Equatable, Decodable {
    public var widthMm: Double, heightMm: Double

    public init(widthMm: Double, heightMm: Double) {
        self.widthMm = widthMm; self.heightMm = heightMm
    }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        self.init(widthMm: try json.get("width"), heightMm: try json.get("height"))
    }
}

/// Text on a page and its area, in mm from the page's top left.
public struct TextBlock: Equatable, Decodable {
    public var text: String, left: Double, top: Double, right: Double, bottom: Double

    public init(text: String, left: Double, top: Double, right: Double, bottom: Double) {
        self.text = text; self.left = left; self.top = top; self.right = right; self.bottom = bottom
    }
}

/// The text of a page in reading order, with spaces and line breaks between its words and lines.
/// `boxes` has the area of each character, a UTF-16 unit as in Kotlin (left, top, right, bottom
/// in mm from the page's top left).
public struct PageText {
    public var text: String
    public var boxes: [Float]
    private let units: [UInt16]

    public init(_ text: String, boxes: [Float]) {
        self.text = text; self.boxes = boxes; units = Array(text.utf16)
    }

    public func left(_ index: Int) -> Float { boxes[4 * index] }
    public func top(_ index: Int) -> Float { boxes[4 * index + 1] }
    public func right(_ index: Int) -> Float { boxes[4 * index + 2] }
    public func bottom(_ index: Int) -> Float { boxes[4 * index + 3] }

    /// The character (not a space) at the point (mm), or the nearest one; -1 if there is none.
    public func indexAt(_ x: Float, _ y: Float) -> Int {
        var best = -1
        var bestDistance = Float.greatestFiniteMagnitude
        for i in units.indices {
            if right(i) <= left(i) || Self.isWhitespace(units[i]) { continue }
            let dx = x < left(i) ? left(i) - x : x > right(i) ? x - right(i) : 0
            let dy = y < top(i) ? top(i) - y : y > bottom(i) ? y - bottom(i) : 0
            // Lines count more than the distance along them
            let distance = dx + 4 * dy
            if distance < bestDistance {
                bestDistance = distance
                best = i
            }
        }
        return best
    }

    /// The text in lines with their areas, for screen readers (PagedDocument.textBlocks of PDF, XPS and DjVu files).
    public func textBlocks() -> [TextBlock] {
        var blocks: [TextBlock] = []
        var start = 0
        for end in 0...units.count {
            if end < units.count && units[end] != 0x0A { continue }
            let line = (start..<end).filter { right($0) > left($0) }
            let string = String(decoding: units[start..<end], as: UTF16.self)
            if !line.isEmpty && !string.allSatisfy(\.isWhitespace) {
                blocks.append(TextBlock(
                    text: string.trimmingCharacters(in: .whitespacesAndNewlines),
                    left: Double(line.map(left).min()!), top: Double(line.map(top).min()!),
                    right: Double(line.map(right).max()!), bottom: Double(line.map(bottom).max()!)
                ))
            }
            start = end + 1
        }
        return blocks
    }

    private static func isWhitespace(_ unit: UInt16) -> Bool {
        UnicodeScalar(unit).map { Character($0).isWhitespace } ?? false
    }
}

/// An outline entry of a PDF, XPS or DjVu file: `level` 1 for the top; the place is `page` and `yMm` from its top.
public struct PageOutlineItem: Equatable, Decodable {
    public var title: String, level: Int, page: Int, yMm: Float

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        title = json.opt("title", ""); level = json.opt("level", 1); page = json.opt("page", 0); yMm = json.opt("y", .nan)
    }
}
