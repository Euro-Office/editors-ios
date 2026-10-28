// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

// Geometry of the paragraph at the cursor for the system's text input: offsets as in `textContext()`.
extension EditorSession {

    /// The cursor lines before the characters at `offsets`, as `caretRect(at:)`; nil without a text cursor.
    public func caretRects(at offsets: [Int]) throws -> [Cursor]? {
        let json = execute("eoEngine.getCaretRects(\(offsets))")
        return json == "null" ? nil : try JSON.decode([Cursor].self, json)
    }

    /// The offset nearest to a point of a page (millimeters) without moving the cursor: 0 or the
    /// text's length for points before or after the paragraph; nil without a text cursor.
    public func textOffset(page: Int, xMm: Double, yMm: Double) -> Int? {
        Int(execute("String(eoEngine.getOffsetAt(\(page), \(xMm), \(yMm)))")).flatMap { $0 < 0 ? nil : $0 }
    }
}

/// The cursor lines of offsets `first...` of a paragraph (`EditorSession.caretRects`), so that the
/// main thread answers the system's text input without waiting for the engine. Valid while the
/// paragraph's `id` and `text` are those of the keyboard's `TextContext`.
public struct TextGeometry: Equatable {
    public let id: String, text: String
    public let first: Int
    public let carets: [Cursor]

    public init(id: String, text: String, first: Int, carets: [Cursor]) {
        self.id = id; self.text = text; self.first = first; self.carets = carets
    }

    public var last: Int { first + carets.count - 1 }

    public func covers(_ context: TextContext?) -> Bool { context?.id == id && context?.text == text }

    public func caret(at offset: Int) -> Cursor? {
        carets.indices.contains(offset - first) ? carets[offset - first] : nil
    }

    /// The offset nearest to a point (millimeters): on the nearest line, then the nearest cursor
    /// in it. Nil above, below or `margin` beside the lines (or on another page), where other
    /// paragraphs, columns or table cells are.
    // ponytail: lines as horizontal bands, rotated text in slides is matched roughly
    public func offset(page: Int, x: Double, y: Double, margin: Double = 5) -> Int? {
        let lines = carets.enumerated().filter { $0.element.page == page }
        guard let top = lines.map({ min($0.element.y1, $0.element.y2) }).min(),
              let bottom = lines.map({ max($0.element.y1, $0.element.y2) }).max(),
              let left = lines.map({ min($0.element.x1, $0.element.x2) }).min(),
              let right = lines.map({ max($0.element.x1, $0.element.x2) }).max(),
              (top...bottom).contains(y), (left - margin...right + margin).contains(x) else { return nil }
        func distance(_ caret: Cursor) -> (Double, Double) {
            let dy = max(min(caret.y1, caret.y2) - y, y - max(caret.y1, caret.y2), 0)
            return (dy, abs((caret.x1 + caret.x2) / 2 - x))
        }
        return lines.min { distance($0.element) < distance($1.element) }.map { first + $0.offset }
    }

    /// The text from `start` to `end` as one box per line (millimeters), within the known offsets.
    public func lineBoxes(from start: Int, to end: Int) -> [(page: Int, x1: Double, y1: Double, x2: Double, y2: Double)] {
        let start = max(start, first), end = min(end, last)
        guard start < end else { return [] }
        var boxes: [(page: Int, x1: Double, y1: Double, x2: Double, y2: Double)] = []
        var previous: Cursor?
        for offset in start...end {
            guard let caret = caret(at: offset) else { continue }
            let x = (caret.x1 + caret.x2) / 2, top = min(caret.y1, caret.y2), bottom = max(caret.y1, caret.y2)
            // The next line: another page, back to the left or below the line
            if let previous, let box = boxes.last, caret.page == previous.page,
               x >= (previous.x1 + previous.x2) / 2 - 0.01, top < box.y2, bottom > box.y1 {
                boxes[boxes.count - 1] = (box.page, min(box.x1, x), min(box.y1, top), max(box.x2, x), max(box.y2, bottom))
            } else {
                boxes.append((caret.page, x, top, x, bottom))
            }
            previous = caret
        }
        return boxes.filter { $0.x2 > $0.x1 }
    }
}
